import SwiftUI
import AppKit
import Darwin

@main struct ClipboardSmoke {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--worker" {
            let store = ClipboardStore(directory: URL(fileURLWithPath: CommandLine.arguments[2]), limit: 5_000_000)
            for index in 0..<10 { _ = try store.save("worker-\(CommandLine.arguments[3])-\(index)") }
            return
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keylight-clipboard-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var passed = false
        defer { if passed { try? FileManager.default.removeItem(at: root) } else { print("Retained fixture: \(root.path)") } }
        let cap: Int64 = 512_000
        let folder = root.appendingPathComponent("limited")
        let store = ClipboardStore(directory: folder, limit: cap)
        func measured() throws -> Int64 {
            var total: Int64 = 0
            for url in [folder] + (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) {
                var info = stat(); precondition(lstat(url.path, &info) == 0)
                total += max(Int64(info.st_size), Int64(info.st_blocks) * 512)
            }
            return total
        }
        var evicted = false
        for index in 0..<45 {
            evicted = try store.save("record-\(index)-" + String(repeating: "x", count: 16_000)) || evicted
            let used = try measured(); precondition(used <= cap, "storage limit exceeded")
        }
        precondition(evicted, "expected bounded eviction")
        let restarted = ClipboardStore(directory: folder, limit: cap)
        let latest = try restarted.page()
        precondition(latest.first?.1.hasPrefix("record-44-") == true, "restart must preserve newest")
        let foreign = folder.appendingPathComponent("user-owned.txt")
        try Data(repeating: 7, count: 64_000).write(to: foreign)
        _ = try restarted.save("after-foreign")
        precondition(FileManager.default.fileExists(atPath: foreign.path), "unowned file must be retained")
        let afterForeign = try measured(); precondition(afterForeign <= cap, "hidden files count against cap")

        // Exercise the actual 2 GB boundary with a sparse fixture; this does not
        // consume 2 GB of physical disk space.
        let fullFolder = root.appendingPathComponent("real-limit")
        try FileManager.default.createDirectory(at: fullFolder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let sparse = fullFolder.appendingPathComponent(".reserved-foreign")
        precondition(FileManager.default.createFile(atPath: sparse.path, contents: nil))
        let sparseHandle = try FileHandle(forWritingTo: sparse)
        try sparseHandle.truncate(atOffset: UInt64(ClipboardStore.limit - 1_000))
        try sparseHandle.close()
        var rejected = false
        do { _ = try ClipboardStore(directory: fullFolder).save("must not overwrite") } catch { rejected = true }
        precondition(rejected && FileManager.default.fileExists(atPath: sparse.path), "2 GB limit must reject without deleting foreign data")

        let concurrentFolder = root.appendingPathComponent("concurrent")
        var workers: [Process] = []
        for index in 0..<2 {
            let worker = Process(); worker.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            worker.arguments = ["--worker", concurrentFolder.path, String(index)]
            try worker.run(); workers.append(worker)
        }
        for worker in workers { worker.waitUntilExit(); precondition(worker.terminationStatus == 0, "concurrent writer failed") }
        let shared = try ClipboardStore(directory: concurrentFolder, limit: 5_000_000).page()
        precondition(shared.count == 20, "concurrent writers lost records")

        let board = NSPasteboard(name: NSPasteboard.Name("org.keylight.fixture." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let history = ClipboardHistory(store: ClipboardStore(directory: root.appendingPathComponent("queue"), limit: 5_000_000), pasteboard: board)
        history.start()
        for index in 0..<12 {
            board.clearContents(); precondition(board.setString("queue-\(index)", forType: .string)); history.poll()
        }
        history.load()
        let deadline = Date().addingTimeInterval(10)
        while history.items.count < 12 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(history.items.count == 12, "queue lost a polled clipboard item")
        board.clearContents(); _ = board.setString("unseen", forType: .string)
        board.clearContents(); _ = board.setString("seen", forType: .string)
        history.poll()
        precondition(history.error == nil, "ownership changes alone must not report a save failure")
        for index in 0..<18 {
            board.clearContents(); _ = board.setString("overflow-\(index)", forType: .string); history.poll()
        }
        precondition(history.error?.contains("queue is full") == true, "bounded queue must report overflow")
        history.finish()
        let drained = try ClipboardStore(directory: root.appendingPathComponent("queue"), limit: 5_000_000).page()
        precondition(drained.count == 28, "accepted items must persist before termination")
        board.clearContents(); _ = board.setString("while-disabled", forType: .string)
        history.poll(); history.start(); history.poll(); history.finish()
        let afterOptIn = try ClipboardStore(directory: root.appendingPathComponent("queue"), limit: 5_000_000).page()
        precondition(afterOptIn.count == 28, "disabled or pre-consent clipboard must not be captured")
        print("PASS: measured cap, real 2 GB boundary, eviction, restart, foreign file accounting, concurrent writers, queued captures, termination drain, opt-in boundary, overflow warning and ownership-gap handling")
        let images = root.appendingPathComponent("images")
        let imageStore = ClipboardStore(directory: images)
        let captures = ClipboardHistory(store: imageStore, pasteboard: board)
        let context = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 512,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 64))
        let source = context.makeImage()!
        func encoded(_ type: String, count: Int = 1) -> Data {
            let buffer = NSMutableData()
            let destination = CGImageDestinationCreateWithData(buffer, type as CFString, count, nil)!
            for _ in 0..<count { CGImageDestinationAddImage(destination, source, nil) }
            precondition(CGImageDestinationFinalize(destination))
            return buffer as Data
        }
        captures.start()
        for type in ["public.png", "public.heic", "public.jpeg", "public.tiff", "com.compuserve.gif"] {
            board.clearContents()
            precondition(board.setData(encoded(type), forType: .init(type)))
            captures.poll()
        }
        for marker in ["org.nspasteboard.ConcealedType", "public.movie", "com.compuserve.gif"] {
            board.clearContents()
            _ = board.setData(Data(), forType: .init(marker))
            _ = board.setData(encoded("public.png"), forType: .png)
            captures.poll()
        }
        let pair = [NSPasteboardItem(), NSPasteboardItem()]
        for item in pair { _ = item.setData(encoded("public.png"), forType: .png) }
        board.clearContents()
        precondition(board.writeObjects(pair))
        captures.poll()
        let file = root.appendingPathComponent("sample.heic")
        try encoded("public.heic").write(to: file)
        board.clearContents()
        let missing = root.appendingPathComponent("missing.jpeg")
        precondition(board.writeObjects([missing as NSURL, file as NSURL]))
        captures.poll()
        captures.finish()
        let reopened = ClipboardStore(directory: images)
        let pictures = try reopened.page(scope: .images)
        precondition(pictures.count == 7, "image count: \(pictures.count)")
        for (name, _) in pictures {
            let bytes = try reopened.data(name)
            precondition(String(decoding: bytes[8..<12], as: UTF8.self) == "WEBP")
            let attrs = try FileManager.default.attributesOfItem(atPath: images.appendingPathComponent(name).path)
            precondition(attrs[.posixPermissions] as? Int == 0o600)
        }
        let animated = try ClipboardImage.encode(encoded("public.png", count: 2))
        precondition(animated == nil)
        func wait(_ ready: () -> Bool) {
            let timeout = Date().addingTimeInterval(5)
            while !ready() && Date() < timeout { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            precondition(ready())
        }
        captures.start()
        captures.load()
        wait { !captures.loading }
        precondition(captures.error == nil, "a stale image URL must not leave a launcher warning")
        print("PASS: skipped missing JPEG and captured the next image without a warning")
        var done = false
        captures.copy(captures.items.last!) { done = true }
        wait { done }
        let restored = NSBitmapImageRep(data: board.data(forType: .png)!)!
        precondition(restored.pixelsWide == 128 && restored.pixelsHigh == 64)
        precondition(restored.colorAt(x: 120, y: 20)!.alphaComponent == 0)
        captures.poll()
        captures.finish()
        let afterCopy = try reopened.page()
        precondition(afterCopy.count == pictures.count)
        let full = String(repeating: "x", count: 2400) + " Café 跨页"
        _ = try reopened.save(full)
        for n in 0..<101 { _ = try reopened.save("record \(n)") }
        captures.load(query: "wrong")
        captures.load(query: "跨页 cafe", scope: .text)
        wait { !captures.loading }
        precondition(captures.items.count == 1 && captures.items[0].preview.contains("Café"))
        done = false
        captures.copy(captures.items[0]) { done = true }
        wait { done }
        precondition(board.string(forType: .string) == full)
        print("PASS: static image formats, HEIC file, GIF/movie/marked exclusions, WebP reopen, alpha, PNG copy, search and full text copy")
        _ = NSApplication.shared
        let uiStore = ClipboardStore(directory: root.appendingPathComponent("ui"))
        _ = try uiStore.save("Meeting notes • Thursday")
        _ = try uiStore.save("https://example.org/guide")
        _ = try uiStore.saveImage(encoded("public.png"))
        _ = try uiStore.save("A small idea for tomorrow")
        let uiHistory = ClipboardHistory(store: uiStore, pasteboard: board)
        uiHistory.start()
        for (index, theme) in ["Liquid Glass", "Nothing", "Windows XP", "Cyberpunk 2077"].enumerated() {
            let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 418), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            let look = LauncherAppearance(theme: theme, dark: index % 2 == 1)
            let view = ClipboardView(history: uiHistory, appearance: look, back: {}, close: {},
                install: { [weak panel] in panel?.clipboardKey = $0 })
                .frame(width: 560, height: 418).foregroundStyle(look.foreground).background(look.background)
                .environment(\.colorScheme, look.dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.24))
            precondition(host.bounds.width == 560 && host.bounds.height == 418)
            if let directory = ProcessInfo.processInfo.environment["CLIPBOARD_RENDER_DIR"] {
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent("clip-\(index).png"))
            }
            precondition(panel.clipboardKey != nil && uiHistory.items.count == 4)
            let command = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!
            board.clearContents()
            precondition(panel.performKeyEquivalent(with: command))
            wait { board.string(forType: .string) == "A small idea for tomorrow" }
            precondition(panel.clipboardKey?(125) == true)
            precondition(panel.performKeyEquivalent(with: command))
            wait { board.data(forType: .png) != nil }
            panel.contentView = nil
        }
        uiHistory.finish()
        print("PASS: four hidden clipboard panels, command-C text and image selection")
        passed = true
    }
}
