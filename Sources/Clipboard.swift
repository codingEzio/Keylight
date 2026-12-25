import AppKit
import SwiftUI
import Darwin
import UniformTypeIdentifiers

// A private directory of durable UTF-8 and WebP records. The cap includes the directory,
// every entry and interrupted temporary files using allocated or logical bytes,
// whichever is larger. Filesystem-internal metadata outside the directory is
// not exposed by macOS and cannot be counted here.
struct ClipboardEvictionError: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

final class ClipboardStore: @unchecked Sendable {
    static let limit: Int64 = 2_000_000_000
    static let maxItemBytes = 16_000_000
    let directory: URL
    let limit: Int64
    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Keylight/Clipboard", isDirectory: true), limit: Int64 = ClipboardStore.limit) { self.directory = directory; self.limit = limit }
    private func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try ConfigStore.requirePrivateDirectory(directory)
        let path = directory.appendingPathComponent(".clipboard.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw ConfigError.io("Cannot open clipboard storage lock.") }
        defer { flock(fd, LOCK_UN); close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw ConfigError.io("Invalid clipboard storage lock.") }
        try ConfigStore.requireNoACL(fd)
        guard flock(fd, LOCK_EX) == 0 else { throw ConfigError.io("Cannot lock clipboard storage.") }
        return try body()
    }
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
    static func timestamp(_ name: String) -> Int64? {
        if name.hasSuffix(".txt") { return Int64(name.prefix(20)) }
        guard name.wholeMatch(of: #/[0-9]{8}-[0-9]{6}-[0-9]{6}-[A-Z0-9]{5}\.webp/#) != nil,
              let date = clock.date(from: String(name.prefix(15))),
              let micros = Int64(name.dropFirst(16).prefix(6)) else { return nil }
        return Int64(date.timeIntervalSince1970) * 1_000_000 + micros
    }
    private func imageName(_ date: Date) -> String {
        let us = Int64(date.timeIntervalSince1970 * 1_000_000)
        let prefix = Self.clock.string(from: Date(timeIntervalSince1970: Double(us / 1_000_000)))
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let suffix = String((0..<5).map { _ in alphabet.randomElement()! })
        return prefix + String(format: "-%06lld-", us % 1_000_000) + suffix + ".webp"
    }
    private struct DirectoryStamp: Equatable {
        let inode: UInt64
        let nlink: UInt16
        let size: Int64
        let mtimeSec: Int
        let mtimeNSec: Int
        static func from(_ info: stat) -> DirectoryStamp {
            DirectoryStamp(
                inode: info.st_ino,
                nlink: info.st_nlink,
                size: info.st_size,
                mtimeSec: info.st_mtimespec.tv_sec,
                mtimeNSec: info.st_mtimespec.tv_nsec
            )
        }
    }
    private var cachedInventory: (stamp: DirectoryStamp, entries: [(URL, Int64)], total: Int64, block: Int64)?

    private func inventory(forceRefresh: Bool = false) throws -> ([(URL, Int64)], Int64, Int64) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try ConfigStore.requirePrivateDirectory(directory)
        var dirInfo = stat()
        guard lstat(directory.path, &dirInfo) == 0, dirInfo.st_uid == geteuid(),
              (dirInfo.st_mode & S_IFMT) == S_IFDIR, dirInfo.st_size >= 0, dirInfo.st_blocks >= 0 else {
            throw ConfigError.io("Cannot safely measure clipboard storage.")
        }
        let stamp = DirectoryStamp.from(dirInfo)
        if !forceRefresh, let cached = cachedInventory, cached.stamp == stamp {
            return (cached.entries, cached.total, cached.block)
        }
        var fs = statfs()
        guard statfs(directory.path, &fs) == 0 else { throw ConfigError.io("Cannot measure clipboard storage.") }
        let block = max(Int64(fs.f_bsize), 4096)
        func charge(_ url: URL, requireDirectory: Bool) throws -> Int64 {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_uid == geteuid(),
                  (info.st_mode & S_IFMT) == (requireDirectory ? S_IFDIR : S_IFREG), info.st_size >= 0, info.st_blocks >= 0 else {
                throw ConfigError.io("Cannot safely measure clipboard storage.")
            }
            return max(Int64(info.st_size), Int64(info.st_blocks) * 512)
        }
        var total = max(Int64(dirInfo.st_size), Int64(dirInfo.st_blocks) * 512)
        var entries: [(URL, Int64, Int64)] = []
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for url in urls {
            let bytes = try charge(url, requireDirectory: false)
            guard total <= Int64.max - bytes else { throw ConfigError.io("Clipboard storage size overflow.") }
            total += bytes
            // Only entries created by Keylight may be evicted or shown.
            let name = url.deletingPathExtension().lastPathComponent
            let parts = name.split(separator: "-", maxSplits: 1)
            if url.pathExtension == "txt", parts.count == 2, parts[0].utf8.count == 20,
               parts[0].utf8.allSatisfy({ (48...57).contains($0) }), UUID(uuidString: String(parts[1])) != nil {
                entries.append((url, bytes, Self.timestamp(url.lastPathComponent) ?? 0))
            } else if url.pathExtension == "webp", let stamp = Self.timestamp(url.lastPathComponent) {
                entries.append((url, bytes, stamp))
            }
        }
        entries.sort { $0.2 == $1.2 ? $0.0.lastPathComponent < $1.0.lastPathComponent : $0.2 < $1.2 }
        let mapped = entries.map { ($0.0, $0.1) }
        cachedInventory = (stamp, mapped, total, block)
        return (mapped, total, block)
    }
    func save(_ text: String, at date: Date = Date()) throws -> Bool {
        guard text.utf8.count <= Self.maxItemBytes else { throw ConfigError.io(NSLocalizedString("Clipboard text exceeds 16 MB and was not saved.", comment: "")) }
        return try withLock { try saveUnlocked(Data(text.utf8), date: date, image: false) }
    }
    func saveImage(_ input: Data, at date: Date = Date()) throws -> Bool {
        guard let data = try ClipboardImage.encode(input) else { return false }
        return try withLock { try saveUnlocked(data, date: date, image: true) }
    }
    private func saveUnlocked(_ data: Data, date: Date, image: Bool) throws -> Bool {
        var (entries, used, block) = try inventory()
        guard limit > 0, block <= 1_048_576 else { throw ConfigError.io("Unsupported clipboard storage capacity.") }
        let charge = ((Int64(data.count) + block - 1) / block) * block
        // Reserve a block for directory growth and enough room for the next item.
        // The cap is enforced before the temporary file is created.
        let overhead = min(block * 16, limit / 4)
        let maxItemCharge = ((Int64(Self.maxItemBytes) + block - 1) / block) * block
        let maxNext = min(maxItemCharge + overhead, max(limit / 2, block * 2))
        let reserve = min(maxNext, limit / 2)
        guard charge + overhead <= limit else { throw ConfigError.io(NSLocalizedString("Clipboard storage is full; the item was not saved.", comment: "")) }
        var removed = false
        do {
        for (url, bytes) in entries {
            if used <= limit - charge - overhead { break }
            try FileManager.default.removeItem(at: url)
            used -= bytes
            removed = true
        }
        if removed { (_, used, _) = try inventory(forceRefresh: true) }
        guard used <= limit - charge - overhead else { throw ConfigError.io(NSLocalizedString("Clipboard storage is full; the item was not saved.", comment: "")) }
        var name = image ? imageName(date) : String(format: "%020llu", UInt64(date.timeIntervalSince1970 * 1_000_000)) + "-" + UUID().uuidString + ".txt"
        while image && FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = imageName(date)
        }
        let destination = directory.appendingPathComponent(name)
        try privateAtomicWrite(data, to: destination)
        var (afterEntries, after, _) = try inventory(forceRefresh: true)
        // If the filesystem allocates unexpectedly more than estimated, reject
        // this new record rather than retain a directory above its stated cap.
        if after > limit {
            try FileManager.default.removeItem(at: destination)
            throw ConfigError.io(NSLocalizedString("Clipboard storage is full; the item was not saved.", comment: ""))
        }
        while after > limit - reserve, afterEntries.count > 1 {
            let first = afterEntries.removeFirst()
            guard first.0 != destination else { break }
            try FileManager.default.removeItem(at: first.0)
            after -= first.1; removed = true
        }
        return removed
        } catch {
            if removed { throw ClipboardEvictionError(underlying: error) }
            throw error
        }
    }
    enum Scope: Int { case all, text, images }
    func page(before: String? = nil, query: String = "", scope: Scope = .all) throws -> [(String, String)] {
        try Task.checkCancellation()
        let names = try withLock {
            try Task.checkCancellation()
            return try inventory().0.reversed().map { $0.0.lastPathComponent }
        }
        let start: Int
        if let before {
            guard let cursor = names.firstIndex(of: before) else { return [] }
            start = cursor + 1
        } else { start = 0 }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var result: [(String, String)] = []
        for name in names.dropFirst(start) {
            try Task.checkCancellation()
            let image = name.hasSuffix(".webp")
            if (image && scope == .text) || (!image && scope == .images) { continue }
            let text: String
            do {
                text = image ? NSLocalizedString("Image", comment: "") + " · " + name :
                    String(decoding: try data(name, prefix: terms.isEmpty ? 1024 : nil), as: UTF8.self)
            } catch {
                if !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) { continue }
                throw error
            }
            var first: String.Index?
            guard terms.allSatisfy({ term in
                guard let match = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) else { return false }
                if first == nil { first = match.lowerBound }
                return true
            }) else { continue }
            let index = first.flatMap { text.index($0, offsetBy: -12, limitedBy: text.startIndex) } ?? text.startIndex
            let snippet = (index == text.startIndex ? "" : "…") + text[index...].prefix(200)
            result.append((name, String(snippet).replacingOccurrences(of: "\n", with: " ")))
            if result.count == 100 { break }
        }
        return result
    }
    func read(_ name: String) throws -> String {
        guard name.hasSuffix(".txt"), let text = String(data: try data(name), encoding: .utf8) else { throw ConfigError.invalid }
        return text
    }
    func data(_ name: String, prefix: Int? = nil) throws -> Data {
        guard !name.contains("/"), !name.hasPrefix("."), Self.timestamp(name) != nil else { throw ConfigError.invalid }
        try ConfigStore.requirePrivateDirectory(directory)
        let fd = open(directory.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw ConfigError.io("Cannot read clipboard history entry.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_size <= (name.hasSuffix(".txt") ? Self.maxItemBytes : 300_000_000) else { throw ConfigError.invalid }
        if let prefix { return try handle.read(upToCount: prefix) ?? Data() }
        return try handle.readToEnd() ?? Data()
    }
}

@MainActor final class ClipboardHistory: ObservableObject {
    struct Item: Identifiable { let id: String; let preview: String; var isImage: Bool { id.hasSuffix(".webp") } }
    @Published var items: [Item] = []
    @Published var error: String?
    @Published var limitNotice = false
    @Published private(set) var recording = false
    private let store: ClipboardStore
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "com.alex.Keylight.clipboard", qos: .utility)
    private var timer: Timer?
    private var change: Int
    private var lastText: String?
    private var pendingCount = 0
    private var pendingBytes = 0
    private let maxPendingCount = 16
    private let maxPendingBytes = 64_000_000
    init(store: ClipboardStore = ClipboardStore(), pasteboard: NSPasteboard = .general) {
        self.store = store; self.pasteboard = pasteboard; self.change = pasteboard.changeCount
    }
    func start() {
        guard timer == nil else { return }
        // Do not capture a clipboard value copied before recording was enabled.
        change = pasteboard.changeCount; lastText = nil; recording = true
        limitNotice = UserDefaults.standard.bool(forKey: "clipboardLimitNotice")
        // Poll twice per second instead of 10 Hz to reduce idle wakeups.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func poll() {
        guard recording else { return }
        let board = pasteboard
        // Ownership changes are not a count of user copy actions. Capture the
        // observed value once so a concurrent change is checked on the next poll.
        let observedChange = board.changeCount
        guard observedChange != change else { return }
        change = observedChange
        // Respect the conventional sensitive/transient pasteboard markers.
        let blocked = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        let types = Set((board.types ?? []) + (board.pasteboardItems ?? []).flatMap(\.types))
        guard !blocked.contains(where: { types.contains(.init($0)) }) else { return }
        let formats = types.compactMap { type in UTType(type.rawValue).map { (type, $0) } }
        guard !formats.contains(where: { $0.1.conforms(to: .gif) || $0.1.conforms(to: .movie) ||
            $0.1.conforms(to: .video) || $0.1.identifier == "public.heics" }) else { return }
        if types.contains(.fileURL) {
            for item in board.pasteboardItems ?? [] {
                guard let value = item.string(forType: .fileURL), let url = URL(string: value), url.isFileURL,
                      let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
                      !type.conforms(to: .gif) else { continue }
                enqueue(bytes: 0, text: nil) { store, date in
                    let data: Data
                    do {
                        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                        guard values.isRegularFile == true, values.isSymbolicLink != true,
                              let size = values.fileSize, size <= 128_000_000 else { throw ClipboardImage.invalid }
                        data = try Data(contentsOf: url, options: .mappedIfSafe)
                    } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
                        // A copied file can disappear before the background reader opens it.
                        return false
                    }
                    return try store.saveImage(data, at: date)
                }
            }
            return
        }
        if formats.contains(where: { $0.1.conforms(to: .image) }) {
            for item in board.pasteboardItems ?? [] {
                let images = item.types.filter { UTType($0.rawValue)?.conforms(to: .image) == true }
                guard !images.isEmpty else { continue }
                // Prefer the encoded source over a flattened TIFF fallback.
                let preferred = images.filter { $0 != .tiff } + images.filter { $0 == .tiff }
                guard let data = preferred.lazy.compactMap({ item.data(forType: $0) }).first else {
                    error = ClipboardImage.invalid.localizedDescription
                    continue
                }
                enqueue(bytes: data.count, text: nil) { try $0.saveImage(data, at: $1) }
            }
            return
        }
        guard let text = board.string(forType: .string), !text.isEmpty, text != lastText else { return }
        let bytes = text.utf8.count
        guard bytes <= ClipboardStore.maxItemBytes else { error = NSLocalizedString("Clipboard text exceeds 16 MB and was not saved.", comment: ""); return }
        enqueue(bytes: bytes, text: text) { try $0.save(text, at: $1) }
    }

    private func enqueue(bytes: Int, text: String?, save: @escaping (ClipboardStore, Date) throws -> Bool) {
        let date = Date()
        guard pendingCount < maxPendingCount, pendingBytes <= maxPendingBytes - bytes else {
            error = NSLocalizedString("Clipboard history queue is full; an item was not saved.", comment: ""); return
        }
        pendingCount += 1; pendingBytes += bytes; lastText = text
        queue.async { [store] in
            let result = Result { try autoreleasepool { try save(store, date) } }
            DispatchQueue.main.async {
                self.pendingCount -= 1; self.pendingBytes -= bytes
                switch result { case .success(let removed): if removed { self.limitNotice = true; UserDefaults.standard.set(true, forKey: "clipboardLimitNotice") }; case .failure(let failure):
                    if failure is ClipboardEvictionError { self.limitNotice = true; UserDefaults.standard.set(true, forKey: "clipboardLimitNotice") }
                    self.lastText = nil; self.error = failure.localizedDescription }
            }
        }
    }
    func stop() { timer?.invalidate(); timer = nil; recording = false }
    func finish() {
        stop()
        // Drain already accepted records before the process exits.
        queue.sync {}
    }
    func dismissNotice() { limitNotice = false; UserDefaults.standard.set(false, forKey: "clipboardLimitNotice") }
    @Published private(set) var loading = false
    @Published private(set) var hasMore = false
    private var search: Task<[(String, String)], Error>?
    private var generation = 0

    func load(more: Bool = false, query: String = "", scope: ClipboardStore.Scope = .all) {
        guard !more || !loading else { return }
        let before = more ? items.last?.id : nil
        generation += 1
        let token = generation
        search?.cancel()
        loading = true
        if !more { items = []; hasMore = false }
        // Wait for captures already accepted on entry, then search independently of saves.
        queue.async {
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                let task = Task.detached(priority: .userInitiated) { [store = self.store] in
                    if !query.isEmpty { try await Task.sleep(for: .milliseconds(80)) }
                    return try store.page(before: before, query: query, scope: scope)
                }
                self.search = task
                Task {
                    let result = await task.result
                    guard token == self.generation else { return }
                    self.loading = false
                    switch result {
                    case .success(let rows):
                        self.items += rows.map { Item(id: $0.0, preview: $0.1) }
                        self.hasMore = rows.count == 100
                    case .failure(let failure): self.error = failure.localizedDescription
                    }
                }
            }
        }
    }

    struct Thumbnail {
        let image: CGImage
        let description: String
    }
    func thumbnail(_ item: Item) async -> Thumbnail? {
        await Task.detached(priority: .utility) { [store] () -> Thumbnail? in
            guard let data = try? store.data(item.id),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96
            ] as CFDictionary) else { return nil }
            let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
            return Thumbnail(image: image, description: "WebP  ·  \(width) × \(height)  ·  \(size)")
        }.value
    }

    private let copies = DispatchQueue(label: "com.alex.Keylight.clipboard.copy", qos: .userInitiated)
    func copy(_ item: Item, completion: @escaping () -> Void) {
        copies.async { [store] in
            let result = Result { () throws -> Data in
                let data = try store.data(item.id)
                return item.isImage ? try ClipboardImage.png(data) : data
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    let board = self.pasteboard
                    board.clearContents()
                    guard board.setData(data, forType: item.isImage ? .png : .string) else {
                        self.error = NSLocalizedString("Could not copy to the clipboard.", comment: "")
                        return
                    }
                    self.change = board.changeCount
                    self.lastText = item.isImage ? nil : String(data: data, encoding: .utf8)
                    completion()
                case .failure(let failure): self.error = failure.localizedDescription
                }
            }
        }
    }
}
