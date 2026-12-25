import AppKit
import Carbon
import Combine
import Foundation
import Darwin

struct Entry: Identifiable {
    let id: String
    let name: String
    let url: URL?
    let icon: NSImage
    let isAction: Bool
    var backgroundOnly = false
    var installerName = false
    var source: AppSource = .common
    var calculatorExpression: String?
    var calculatorAnswer: String?
    var isCalculatorError = false

    var isCalculator: Bool { calculatorExpression != nil }
    var isParallelsApp: Bool { source.isParallels }
    var sourceBadge: String? { source.badgeLabel }
}

@MainActor final class Model: ObservableObject {
    static let emptyTrashID = "keylight:empty-trash"
    static let calculatorID = "keylight:calculator"

    let requests = RequestModel()
    let clipboard = ClipboardHistory()

    @Published var theme = "Liquid Glass" {
        didSet { save(\.theme, theme) }
    }
    @Published var modifier = "⌘" {
        didSet {
            save(\.modifier, modifier)
            if ready && !reloading { registerHotKey() }
        }
    }
    @Published var key = "Space" {
        didSet {
            save(\.key, key)
            if ready && !reloading { registerHotKey() }
        }
    }
    @Published var folders: [String] = KeylightConfig().folders {
        didSet {
            save(\.folders, folders)
            if ready && !reloading {
                watchAppFolders()
                refresh()
            }
        }
    }
    @Published var excluded: [String] = [] {
        didSet {
            save(\.excluded, excluded)
            if ready && !reloading { refresh() }
        }
    }
    @Published var scripts = "" {
        didSet {
            save(\.scripts, scripts)
            if ready && !reloading {
                watchAppFolders()
                refresh()
            }
        }
    }
    @Published var clipboardHistoryEnabled = false {
        didSet {
            save(\.clipboardHistoryEnabled, clipboardHistoryEnabled)
            if ready && !reloading {
                if clipboardHistoryEnabled { clipboard.start() }
                else { clipboard.stop() }
            }
        }
    }
    @Published var iconStyle = "Original" {
        didSet {
            save(\.iconStyle, iconStyle)
            if ready && !reloading { refresh() }
        }
    }
    @Published var aliases: [String: [String]] = [:] {
        didSet { results.invalidate() }
    }
    @Published private(set) var searchHistory = SearchHistory() {
        didSet { results.invalidate() }
    }
    @Published private(set) var learningError: String?
    @Published private(set) var recentCommands: [String] = []
    @Published var query = ""
    @Published var selected = 0
    @Published var entries: [Entry] = [] {
        didSet { results.invalidate() }
    }
    @Published var allApps: [Entry] = []
    @Published var isScanning = false
    @Published var unavailableFolders: [String] = []
    @Published var discoveredExtraFolders: [ExtraAppFolder] = []
    @Published var excludedNotice: String?
    @Published var error: String?

    var hotkey: EventHotKeyRef?
    var launch: (() -> Void)?

    private let recentQueue = DispatchQueue(label: "local.keylight.recent-commands", qos: .utility)
    private let scanQueue = DispatchQueue(label: "local.keylight.scan", qos: .userInitiated)
    private let learningQueue = DispatchQueue(label: "local.keylight.search-learning", qos: .utility)
    private let results = SearchResults<Entry>()

    private var recentUnreadable = false
    private var ready = false
    private var reloading = false
    private var refreshVersion = 0
    private var commandRunning = false
    private var pendingScan: DispatchWorkItem?
    private var noticeDismissTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var configWatcher: DispatchSourceFileSystemObject?

    private lazy var appFolderWatcher = AppFolderWatcher { [weak self] rewatch in
        guard let self else { return }
        if rewatch { self.watchAppFolders() }
        self.refresh()
    }

    private lazy var emptyTrashEntry = Entry(
        id: Self.emptyTrashID,
        name: NSLocalizedString("Empty Trash", comment: ""),
        url: nil,
        icon: NSImage(systemSymbolName: "trash", accessibilityDescription: nil) ?? NSImage(),
        isAction: true
    )

    init() {
        loadSettings()
        do {
            recentCommands = try RecentCommandsStore.read()
            if recentCommands.isEmpty {
                recentCommands = Array(searchHistory.queries.reversed().map(\.text).prefix(50))
            }
        } catch {
            recentUnreadable = true
            self.error = error.localizedDescription
        }
        ready = true
        watchAppFolders()
        startConfigWatcher()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.alex.Keylight.configChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.loadSettings() }
        }
    }

    private func startConfigWatcher() {
        let fd = open(ConfigStore.file.deletingLastPathComponent().path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.loadSettings() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        configWatcher = source
    }

    private func save<T>(_ path: WritableKeyPath<KeylightConfig, T>, _ value: T) {
        guard ready, !reloading else { return }
        do {
            try ConfigStore.update { $0[keyPath: path] = value }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadSettings() {
        do {
            let c = try ConfigStore.read()
            requests.apply(c.requests)
            let wasReady = ready
            let shortcutChanged = modifier != c.modifier || key != c.key
            let clipboardChanged = clipboardHistoryEnabled != c.clipboardHistoryEnabled
            let scanChanged = folders != c.folders
                || excluded != c.excluded
                || scripts != c.scripts
                || iconStyle != c.iconStyle

            reloading = true
            if clipboardHistoryEnabled != c.clipboardHistoryEnabled { clipboardHistoryEnabled = c.clipboardHistoryEnabled }
            if theme != c.theme { theme = c.theme }
            if modifier != c.modifier { modifier = c.modifier }
            if key != c.key { key = c.key }
            if folders != c.folders { folders = c.folders }
            if excluded != c.excluded { excluded = c.excluded }
            if scripts != c.scripts { scripts = c.scripts }
            if iconStyle != c.iconStyle { iconStyle = c.iconStyle }
            if aliases != c.aliases { aliases = c.aliases }
            reloading = false

            if wasReady && clipboardChanged {
                if clipboardHistoryEnabled { clipboard.start() }
                else { clipboard.stop() }
            }
            if wasReady && shortcutChanged { registerHotKey() }
            if wasReady && scanChanged {
                watchAppFolders()
                refresh()
            }
        } catch {
            reloading = false
            self.error = error.localizedDescription
        }

        do {
            let history = try SearchHistoryStore.read()
            applySearchHistory(history)
            learningError = nil
        } catch {
            learningError = error.localizedDescription
        }
    }

    private func watchAppFolders() {
        let watched = folders + (scripts.isEmpty ? [] : [scripts])
        if !appFolderWatcher.watch(watched) {
            error = NSLocalizedString("Automatic app updates unavailable; use Refresh Apps.", comment: "")
        }
    }

    // MARK: - Search & Calculator

    var matches: [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return results.forQuery(q) { rankedEntries(q) }
    }

    /// Excluded apps that still match the current search query, so hidden apps
    /// never appear to vanish without explanation.
    func hiddenMatches(limit: Int = 3) -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let excludedSet = Set(excluded.map(AppScanner.canonicalPath))
        let hidden = allApps.filter { excludedSet.contains($0.id) }
        guard !hidden.isEmpty else { return [] }
        let ranked = Search.ordered(
            hidden,
            query: q,
            name: { $0.name },
            aliases: { aliases[$0.id] ?? [] },
            identity: { $0.id },
            history: searchHistory
        )
        return Array(ranked.prefix(limit))
    }

    var staleExcludedPaths: [String] {
        let fs = FileManager.default
        return excluded.filter { !fs.fileExists(atPath: $0) }
    }

    private func rankedEntries(_ q: String) -> [Entry] {
        var combined: [Entry] = []
        if let calc = calculatorEntry(for: q) {
            combined.append(calc)
        }
        let ranked = Search.ordered(
            entries + [emptyTrashEntry],
            query: q,
            name: { $0.name },
            aliases: { entry in
                if entry.id == Self.emptyTrashID { return ["emp", "empty trash"] }
                return SystemSettings.find(entry.id)?.aliases ?? (entry.isAction ? [] : (aliases[entry.id] ?? []))
            },
            identity: { $0.id },
            history: searchHistory,
            priority: { $0.isAction ? 1 : 0 }
        )
        combined.append(contentsOf: ranked)
        return combined
    }

    private func calculatorEntry(for query: String) -> Entry? {
        guard let evaluation = Calculator.evaluate(query) else { return nil }
        let icon = NSImage(systemSymbolName: "equal.circle", accessibilityDescription: nil) ?? NSImage()
        switch evaluation {
        case .value(let expression, let answer):
            return Entry(
                id: Self.calculatorID,
                name: answer,
                url: nil,
                icon: icon,
                isAction: true,
                calculatorExpression: expression,
                calculatorAnswer: answer,
                isCalculatorError: false
            )
        case .divisionByZero(let expression):
            return Entry(
                id: Self.calculatorID,
                name: NSLocalizedString("Cannot divide by zero", comment: ""),
                url: nil,
                icon: icon,
                isAction: true,
                calculatorExpression: expression,
                calculatorAnswer: nil,
                isCalculatorError: true
            )
        }
    }

    // MARK: - App Discovery

    func refresh() {
        refreshVersion += 1
        isScanning = true
        let version = refreshVersion
        let currentFolders = folders
        let currentExcluded = excluded
        let currentScripts = scripts
        let currentIconStyle = iconStyle

        pendingScan?.cancel()
        let work = DispatchWorkItem {
            let scanned = AppScanner.scan(
                folders: currentFolders,
                excluded: currentExcluded,
                includeExcluded: true
            )
            var found: [Entry] = []
            var allAppEntries: [Entry] = []

            for app in scanned.apps {
                let item = Entry(
                    id: app.id,
                    name: app.name,
                    url: app.url,
                    icon: AppIcons.load(path: app.id, style: currentIconStyle),
                    isAction: false,
                    backgroundOnly: app.backgroundOnly,
                    installerName: app.installerName,
                    source: app.source
                )
                allAppEntries.append(item)
                if app.visible {
                    found.append(item)
                }
            }

            let scriptResult = AppScanner.scanScripts(at: currentScripts)
            let terminalIcon = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil) ?? NSImage()
            for script in scriptResult.items {
                found.append(Entry(
                    id: script.url.path,
                    name: script.name,
                    url: script.url,
                    icon: terminalIcon,
                    isAction: true
                ))
            }

            for destination in SystemSettings.destinations {
                found.append(Entry(
                    id: destination.id,
                    name: destination.name,
                    url: destination.url,
                    icon: NSImage(systemSymbolName: destination.symbol, accessibilityDescription: nil) ?? NSImage(),
                    isAction: true
                ))
            }

            found.append(Entry(
                id: "system-theme",
                name: NSLocalizedString("Toggle Dark Mode", comment: ""),
                url: nil,
                icon: NSImage(systemSymbolName: "moon", accessibilityDescription: nil) ?? NSImage(),
                isAction: true
            ))

            let sortedFound = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let extraFolders = AppScanner.discoverExtraFolders(current: currentFolders)

            DispatchQueue.main.async {
                guard version == self.refreshVersion else { return }
                let oldMatches = self.matches
                let previousIndex = self.selected
                let previousID = oldMatches.indices.contains(previousIndex) ? oldMatches[previousIndex].id : nil
                self.entries = sortedFound
                let newMatches = self.matches
                self.selected = previousID.flatMap { id in
                    newMatches.firstIndex { $0.id == id }
                } ?? min(previousIndex, max(0, newMatches.count - 1))
                self.allApps = allAppEntries
                self.unavailableFolders = scanned.unavailable
                self.discoveredExtraFolders = extraFolders
                self.isScanning = false
            }
        }
        pendingScan = work
        scanQueue.async(execute: work)
    }

    // MARK: - Folders, Exclusions & Aliases

    func addFolder(_ path: String) {
        let canonical = AppScanner.canonicalPath(path)
        guard !folders.contains(where: { AppScanner.canonicalPath($0) == canonical }) else { return }
        folders = folders + [path]
    }

    func removeFolder(_ path: String) {
        folders = folders.filter { $0 != path }
    }

    func removeStaleExclusions() {
        let fs = FileManager.default
        let kept = excluded.filter { fs.fileExists(atPath: $0) }
        guard kept.count != excluded.count else { return }
        excluded = kept
    }

    @discardableResult func setAppVisible(path: String, visible: Bool) -> Bool {
        let canonical = AppScanner.canonicalPath(path)
        do {
            try ConfigStore.update { config in
                config.excluded.removeAll { AppScanner.canonicalPath($0) == canonical }
                if !visible { config.excluded.append(canonical) }
            }
            loadSettings()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func excludeSelectedApp(undoManager: UndoManager?) {
        let currentMatches = matches
        guard currentMatches.indices.contains(selected) else { return }
        let entry = currentMatches[selected]
        guard !entry.isAction, !entry.isCalculator else { return }

        let previousIndex = selected
        guard setAppVisible(path: entry.id, visible: false) else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Couldn’t exclude app", comment: "")
            alert.informativeText = error ?? ""
            alert.runModal()
            return
        }
        entries.removeAll { $0.id == entry.id }
        selected = min(previousIndex, max(0, matches.count - 1))
        showExcludedNotice(String(format: NSLocalizedString("Hidden %@. Press ⌘Z to undo.", comment: ""), entry.name))
        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreExcludedApp(entry)
        }
    }

    private func showExcludedNotice(_ message: String) {
        noticeDismissTask?.cancel()
        excludedNotice = message
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.excludedNotice = nil
        }
    }

    func dismissExcludedNotice() {
        noticeDismissTask?.cancel()
        excludedNotice = nil
    }

    private func restoreExcludedApp(_ entry: Entry) {
        let canonical = AppScanner.canonicalPath(entry.id)
        guard excluded.contains(where: { AppScanner.canonicalPath($0) == canonical }) else { return }
        guard setAppVisible(path: entry.id, visible: true) else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Couldn’t restore app", comment: "")
            alert.informativeText = error ?? ""
            alert.runModal()
            return
        }
        dismissExcludedNotice()
        if let app = allApps.first(where: { $0.id == entry.id }),
           !entries.contains(where: { $0.id == entry.id }) {
            entries.append(app)
            entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if let index = matches.firstIndex(where: { $0.id == entry.id }) {
            selected = index
        }
    }

    func changeAlias(path: String, alias: String, add: Bool) {
        let value = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let canonical = AppScanner.canonicalPath(path)
        do {
            try ConfigStore.update { config in
                var values = config.aliases[canonical] ?? []
                if add {
                    if !values.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                        values.append(value)
                    }
                } else {
                    values.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
                }
                if values.isEmpty { config.aliases.removeValue(forKey: canonical) }
                else { config.aliases[canonical] = values }
            }
            loadSettings()
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Learning & Recent Commands

    private func applySearchHistory(_ history: SearchHistory) {
        guard searchHistory != history else { return }
        let previous = matches
        let selectedID = previous.indices.contains(selected) ? previous[selected].id : nil
        searchHistory = history
        if let selectedID, let index = matches.firstIndex(where: { $0.id == selectedID }) {
            selected = index
        }
    }

    private func rememberSearch(query: String, app: String) {
        guard !SearchHistory.normalized(query).isEmpty else { return }
        learningQueue.async { [weak self] in
            do {
                let history = try SearchHistoryStore.record(query: query, app: app)
                DispatchQueue.main.async {
                    self?.applySearchHistory(history)
                    self?.learningError = nil
                }
            } catch {
                DispatchQueue.main.async {
                    self?.learningError = error.localizedDescription
                }
            }
        }
    }

    func resetSearchLearning() {
        learningQueue.async { [weak self] in
            do {
                let history = try SearchHistoryStore.reset()
                DispatchQueue.main.async {
                    self?.applySearchHistory(history)
                    self?.learningError = nil
                }
            } catch {
                DispatchQueue.main.async {
                    self?.learningError = error.localizedDescription
                }
            }
        }
    }

    func rememberCommand(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recentUnreadable, !value.isEmpty, value.utf8.count <= 128 else { return }
        recentCommands.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        recentCommands.insert(value, at: 0)
        if recentCommands.count > 50 { recentCommands.removeLast(recentCommands.count - 50) }
        let snapshot = recentCommands
        recentQueue.async { [weak self] in
            do {
                try RecentCommandsStore.save(snapshot)
            } catch {
                DispatchQueue.main.async { self?.error = error.localizedDescription }
            }
        }
    }

    // MARK: - Execution

    private func report(_ text: String) {
        error = text
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Command failed", comment: "")
        alert.informativeText = text
        alert.runModal()
    }

    @discardableResult func copyCalculatorResult(_ answer: String) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(answer, forType: .string) else {
            error = NSLocalizedString("Could not copy to the clipboard.", comment: "")
            return false
        }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: NSLocalizedString("Copied", comment: ""),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
        return true
    }

    func run(_ e: Entry) {
        if let answer = e.calculatorAnswer {
            rememberCommand(query)
            _ = copyCalculatorResult(answer)
            return
        }
        guard !e.isCalculatorError else { return }

        rememberCommand(query)
        if !e.isAction, let url = e.url {
            let selectedQuery = query
            let appID = e.id
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, err in
                DispatchQueue.main.async {
                    if let err { self.report(err.localizedDescription) }
                    else { self.rememberSearch(query: selectedQuery, app: appID) }
                }
            }
            return
        }

        if let setting = SystemSettings.find(e.id) {
            runSystemSetting(setting)
            return
        }

        guard !commandRunning else {
            report(NSLocalizedString("A command is already running.", comment: ""))
            return
        }
        let executable = e.id == "system-theme"
            ? Bundle.main.url(forResource: "toggle-dark-mode", withExtension: "sh")
            : e.url
        guard let executable else {
            report(NSLocalizedString("Command not found.", comment: ""))
            return
        }
        let process = Process()
        process.executableURL = executable
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.commandRunning = false
                if proc.terminationStatus != 0 {
                    self.report(String(format: NSLocalizedString("Command exited with status %d.", comment: ""), proc.terminationStatus))
                }
            }
        }
        do {
            commandRunning = true
            try process.run()
        } catch {
            commandRunning = false
            report(error.localizedDescription)
        }
    }

    private func runSystemSetting(_ setting: SystemSetting) {
        if SettingsNavigator.needsAccessibility(setting) && !SettingsNavigator.requestAccessIfNeeded() {
            let messageKey: String
            if #available(macOS 27, *) {
                messageKey = "Allow Keylight in System Settings → Privacy & Security → System & App Protection Override, then run this shortcut again."
            } else {
                messageKey = "Allow Keylight in System Settings → Privacy & Security → Accessibility, then run this shortcut again."
            }
            let message = NSLocalizedString(messageKey, comment: "")
            error = message
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Command failed", comment: "")
            alert.informativeText = message
            alert.addButton(withTitle: NSLocalizedString("Open System Settings", comment: ""))
            alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
            if alert.runModal() == .alertFirstButtonReturn {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                if !NSWorkspace.shared.open(url) {
                    report(NSLocalizedString("Couldn’t open System Settings.", comment: ""))
                }
            }
            return
        }
        guard NSWorkspace.shared.open(setting.url) else {
            report(NSLocalizedString("Couldn’t open System Settings.", comment: ""))
            return
        }
        if SettingsNavigator.needsAccessibility(setting) {
            DispatchQueue.global(qos: .userInitiated).async {
                if !SettingsNavigator.navigate(setting) {
                    DispatchQueue.main.async {
                        self.report(NSLocalizedString("Couldn’t locate the control in System Settings. Please open it manually.", comment: ""))
                    }
                }
            }
        }
    }

    // MARK: - Global Hotkey

    func registerHotKey() {
        if let hotkey {
            UnregisterEventHotKey(hotkey)
            self.hotkey = nil
        }
        let keys: [String: UInt32] = [
            "Space": 49, "A": 0, "B": 11, "C": 8, "D": 2, "E": 14, "F": 3, "G": 5,
            "H": 4, "I": 34, "J": 38, "K": 40, "L": 37, "M": 46, "N": 45, "O": 31,
            "P": 35, "Q": 12, "R": 15, "S": 1, "T": 17, "U": 32, "V": 9, "W": 13,
            "X": 7, "Y": 16, "Z": 6,
        ]
        let mods: [String: UInt32] = [
            "⌘": UInt32(cmdKey),
            "⌥": UInt32(optionKey),
            "⌃": UInt32(controlKey),
            "⌘ ⇧": UInt32(cmdKey | shiftKey),
            "⌘ ⌥": UInt32(cmdKey | optionKey),
            "⌃ ⌥": UInt32(controlKey | optionKey),
            "⌘ ⌥ ⇧": UInt32(cmdKey | optionKey | shiftKey),
        ]
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keys[key] ?? 49,
            mods[modifier] ?? UInt32(cmdKey),
            EventHotKeyID(signature: 0x4B4C4954, id: 1),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        hotkey = ref
        if status == noErr {
            error = nil
        } else {
            error = "Shortcut unavailable (\(status)). Choose another shortcut or change Spotlight in System Settings."
        }
    }
}
