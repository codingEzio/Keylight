import AppKit
import ApplicationServices
import Darwin
import Foundation

enum CLI {
    static let help = """
    Keylight — local launcher
    Usage:
      Keylight search [TEXT]            List matching apps, commands, and calculator results
      Keylight apps [all|background|installers] [TEXT]
      Keylight run NAME                 Open an exact app or run a command
      Keylight config show              Print current settings as JSON
      Keylight config export FILE       Export settings to FILE
      Keylight config import FILE       Validate and replace settings from FILE
      Keylight config theme THEME       Set search theme
      Keylight config shortcut MOD KEY  Set shortcut (for example: '⌘' Space)
      Keylight config folder add|remove PATH
      Keylight config folder discover   List suggested app folders outside common paths
      Keylight config exclude add|remove APP_PATH
      Keylight config scripts PATH|clear
      Keylight config icons Original|System
      Keylight config clipboard on|off Enable or disable text and image clipboard recording
      Keylight config alias add|remove APP_PATH ALIAS
      Keylight config learning reset    Reset learned search ranking
      Keylight config requests FIELD VALUE
        FIELD: root, queue, model, effort, permissions, pins
        root sets one directory; pins use comma-separated IDs
      Keylight config requests directories [PATH ...]
                                       Set the local project directories
      Keylight projects refresh         Scan configured project directories
      Keylight projects list [TEXT]     List scoped projects and local paths
      Keylight request add [--project ID] TEXT
                                       Persist a local request and print receipt JSON
      Keylight request list [PROJECT_ID] List unconsumed requests as JSON
      Keylight request append FILE TEXT Append to an unconsumed request
      Keylight --help                   Show this help
    KEYLIGHT_CONFIG overrides the settings file path.
    """

    struct Item {
        let name: String
        let path: String
        let command: Bool
        var aliases: [String] = []
        var visible = true
        var backgroundOnly = false
        var installerName = false
        var source: AppSource = .common
    }

    static func items(
        _ config: KeylightConfig,
        includeExcluded: Bool = false,
        includeCommands: Bool = true,
        home: String = NSHomeDirectory()
    ) throws -> [Item] {
        let scanned = AppScanner.scan(
            folders: config.folders,
            excluded: config.excluded,
            home: home,
            includeExcluded: includeExcluded
        )
        var failures = scanned.unavailable
        var out = scanned.apps.map { app in
            Item(
                name: app.name,
                path: app.id,
                command: false,
                visible: app.visible,
                backgroundOnly: app.backgroundOnly,
                installerName: app.installerName,
                source: app.source
            )
        }

        if includeCommands && !config.scripts.isEmpty {
            let scripts = AppScanner.scanScripts(at: config.scripts)
            if scripts.failed { failures.append(config.scripts) }
            for script in scripts.items {
                out.append(Item(name: script.name, path: script.url.path, command: true))
            }
        }

        if includeCommands {
            out.append(contentsOf: SystemSettings.destinations.map {
                Item(name: $0.name, path: $0.id, command: true, aliases: $0.aliases)
            })
            out.append(Item(
                name: NSLocalizedString("Empty Trash", comment: ""),
                path: "keylight:empty-trash",
                command: true,
                aliases: ["emp", "empty trash"]
            ))
        }

        guard failures.isEmpty else {
            throw ConfigError.io("Cannot read configured folders: " + failures.joined(separator: ", "))
        }

        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let darkModeScript = executable
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/toggle-dark-mode.sh")
            .path
        if includeCommands && FileManager.default.isExecutableFile(atPath: darkModeScript) {
            out.append(Item(name: "Toggle Dark Mode", path: darkModeScript, command: true))
        }

        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func run(_ args: [String]) -> Int32 {
        do {
            if args == ["--help"] || args == ["help"] {
                print(help)
                return 0
            }
            if args.first == "projects" {
                let settings = try ConfigStore.read().requests
                if args == ["projects", "refresh"] {
                    print("\(ProjectCatalog.scan(settings).count) local projects found")
                    return 0
                }
                if args.count >= 2, args.count <= 3, args[1] == "list" {
                    for item in ProjectCatalog.matching(args.count == 3 ? args[2] : "", in: ProjectCatalog.scan(settings)) {
                        print("\(item.project.id)\t\(item.project.name)\t\(item.project.category)\t\(item.path ?? "unavailable")")
                    }
                    return 0
                }
            }
            if args.count >= 2, args[0] == "request", args[1] == "add" {
                let settings = try ConfigStore.read().requests
                var project: LocalProject?
                let text: String
                if args.count == 3 {
                    text = args[2]
                } else if args.count == 5, args[2] == "--project" {
                    let matches = ProjectCatalog.scan(settings).filter { $0.project.id == args[3] || $0.path == args[3] }
                    guard matches.count == 1, let selected = matches.first, selected.path != nil else {
                        throw ConfigError.io("Choose one available project ID or checkout path.")
                    }
                    project = selected
                    text = args[4]
                } else {
                    throw ConfigError.io(help)
                }
                let request = try DevelopmentRequest(text: text, project: project, settings: settings)
                let receipt = try project == nil
                    ? RequestQueue.save(request, folder: settings.queueFolder)
                    : RequestPool.save(request, folder: settings.queueFolder)
                print(String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self))
                return 0
            }
            if args.count >= 2, args[0] == "request", args[1] == "list", args.count <= 3 {
                let settings = try ConfigStore.read().requests
                let snapshot = try RequestPool.scan(folder: settings.queueFolder)
                let entries = snapshot.entries.filter { args.count == 2 || $0.projectID == args[2] }
                print(String(decoding: try JSONEncoder().encode(entries), as: UTF8.self))
                guard snapshot.unreadable.isEmpty else {
                    throw ConfigError.io("Some requests could not be read. Original files are preserved.")
                }
                return 0
            }
            if args.count == 4, args[0] == "request", args[1] == "append" {
                let settings = try ConfigStore.read().requests
                let entry = try RequestPool.locate(file: args[2], folder: settings.queueFolder)
                let original = try RequestPool.load(entry, folder: settings.queueFolder)
                let result = try RequestPool.append(args[3], to: original, entry: entry, folder: settings.queueFolder)
                print(String(decoding: try JSONEncoder().encode(result.1), as: UTF8.self))
                return 0
            }
            if args.first == "config" {
                if args.starts(with: ["config", "requests", "directories"]) {
                    try ConfigStore.update { $0.requests.projectDirectories = Array(args.dropFirst(3)) }
                    return 0
                }
                if args.count == 4, args[1] == "requests" {
                    guard ["root", "queue", "model", "effort", "permissions", "pins"].contains(args[2]) else {
                        throw ConfigError.io(help)
                    }
                    try ConfigStore.update { config in
                        switch args[2] {
                        case "root": config.requests.projectDirectories = [args[3]]
                        case "queue": config.requests.queueFolder = args[3]
                        case "model": config.requests.model = args[3]
                        case "effort": config.requests.reasoningEffort = args[3]
                        case "permissions": config.requests.permissionsProfile = args[3]
                        case "pins": config.requests.pinnedProjects = args[3].split(separator: ",").map(String.init)
                        default: break
                        }
                    }
                    return 0
                }
                if args.count == 3, args[1] == "clipboard", ["on", "off"].contains(args[2]) {
                    try ConfigStore.update { $0.clipboardHistoryEnabled = args[2] == "on" }
                    return 0
                }
                if args == ["config", "learning", "reset"] {
                    try SearchHistoryStore.reset()
                    return 0
                }
                if args == ["config", "folder", "discover"] {
                    let config = try ConfigStore.read()
                    for folder in AppScanner.discoverExtraFolders(current: config.folders) {
                        print("\(folder.label)\t\(folder.path)")
                    }
                    return 0
                }
                if args.count == 2, args[1] == "show" {
                    print(String(decoding: try ConfigStore.encode(ConfigStore.read()), as: UTF8.self))
                    return 0
                }
                if args.count == 3, args[1] == "export" {
                    let config = try ConfigStore.read()
                    try ConfigStore.encode(config).write(to: URL(fileURLWithPath: args[2]), options: .atomic)
                    return 0
                }
                if args.count == 3, args[1] == "import" {
                    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
                    try ConfigStore.replace(ConfigStore.decode(data))
                    return 0
                }
                if args.count == 5, args[1] == "alias", ["add", "remove"].contains(args[2]) {
                    let path = AppScanner.canonicalPath(args[3])
                    let value = args[4].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { throw ConfigError.invalid }
                    try ConfigStore.update { config in
                        var values = config.aliases[path] ?? []
                        if args[2] == "add" {
                            if !values.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                                values.append(value)
                            }
                        } else {
                            values.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
                        }
                        if values.isEmpty { config.aliases.removeValue(forKey: path) }
                        else { config.aliases[path] = values }
                    }
                    return 0
                }
                if args.count == 3, args[1] == "icons" {
                    try ConfigStore.update { $0.iconStyle = args[2] }
                    return 0
                }
                if args.count == 3, args[1] == "theme" {
                    try ConfigStore.update { $0.theme = args[2] }
                    return 0
                }
                if args.count == 4, args[1] == "shortcut" {
                    try ConfigStore.update { $0.modifier = args[2]; $0.key = args[3] }
                    return 0
                }
                if args.count == 3, args[1] == "scripts" {
                    let path = args[2] == "clear" ? "" : URL(fileURLWithPath: args[2]).standardizedFileURL.path
                    try ConfigStore.update { $0.scripts = path }
                    return 0
                }
                if args.count == 4, ["folder", "exclude"].contains(args[1]), ["add", "remove"].contains(args[2]) {
                    let isFolder = args[1] == "folder"
                    let path = isFolder
                        ? URL(fileURLWithPath: args[3]).standardizedFileURL.path
                        : AppScanner.canonicalPath(args[3])
                    try ConfigStore.update { config in
                        if isFolder {
                            if args[2] == "add" {
                                if !config.folders.contains(where: { AppScanner.canonicalPath($0) == AppScanner.canonicalPath(path) }) {
                                    config.folders.append(path)
                                }
                            } else {
                                config.folders.removeAll { $0 == path || AppScanner.canonicalPath($0) == AppScanner.canonicalPath(path) }
                            }
                        } else {
                            if args[2] == "add" {
                                if !config.excluded.contains(where: { AppScanner.canonicalPath($0) == path }) {
                                    config.excluded.append(path)
                                }
                            } else {
                                config.excluded.removeAll { AppScanner.canonicalPath($0) == path }
                            }
                        }
                    }
                    return 0
                }
            }
            if args.first == "apps", args.count <= 3 {
                let category = args.count >= 2 ? args[1] : "all"
                guard ["all", "background", "installers"].contains(category) else { throw ConfigError.io(help) }
                let query = args.count == 3 ? args[2] : ""
                let entries = try items(ConfigStore.read(), includeExcluded: true, includeCommands: false)
                for item in entries where !item.command
                    && (query.isEmpty || item.name.localizedStandardContains(query))
                    && (category == "all" || (category == "background" && item.backgroundOnly) || (category == "installers" && item.installerName)) {
                    print("\(item.visible ? "show" : "hide")\t\(item.name)\t\(item.path)")
                }
                return 0
            }
            if args.first == "search", args.count <= 2 {
                let q = (args.count == 2 ? args[1] : "").trimmingCharacters(in: .whitespacesAndNewlines)
                let config = try ConfigStore.read()
                if let evaluation = Calculator.evaluate(q) {
                    switch evaluation {
                    case .value(let expression, let answer):
                        print("\(answer)\tcalc\t\(expression)")
                    case .divisionByZero(let expression):
                        print("Cannot divide by zero\tcalc-error\t\(expression)")
                    }
                }
                let results = Search.ordered(
                    try items(config),
                    query: q,
                    name: { $0.name },
                    aliases: { $0.command ? $0.aliases : (config.aliases[$0.path] ?? []) },
                    identity: { $0.path },
                    history: try SearchHistoryStore.read(),
                    priority: { $0.command ? 1 : 0 }
                )
                for item in results {
                    let kind = item.command ? "command" : "app"
                    if let badge = item.source.badgeLabel, !item.command {
                        print("\(item.name)\t\(kind)\t\(item.path)\t\(badge)")
                    } else {
                        print("\(item.name)\t\(kind)\t\(item.path)")
                    }
                }
                return 0
            }
            if args.count == 2, args[0] == "run" {
                let config = try ConfigStore.read()
                let results = try items(config).filter {
                    $0.name.caseInsensitiveCompare(args[1]) == .orderedSame
                        || (!$0.command && (config.aliases[$0.path] ?? []).contains { $0.caseInsensitiveCompare(args[1]) == .orderedSame })
                }
                guard results.count == 1, let item = results.first else {
                    throw ConfigError.io(results.isEmpty ? "No exact match." : "Multiple exact matches; choose a unique name.")
                }
                let setting = SystemSettings.find(item.path)
                if let setting, SettingsNavigator.needsAccessibility(setting) {
                    guard AXIsProcessTrusted() else {
                        throw ConfigError.io("Allow Keylight in System Settings → Privacy & Security → Accessibility, then try again.")
                    }
                    guard NSWorkspace.shared.open(setting.url), SettingsNavigator.navigate(setting) else {
                        throw ConfigError.io("Could not locate the control in System Settings.")
                    }
                    return 0
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: item.command && setting == nil ? item.path : "/usr/bin/open")
                if let setting {
                    process.arguments = [setting.url.absoluteString]
                } else if !item.command {
                    process.arguments = [item.path]
                }
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            }
            throw ConfigError.io(help)
        } catch {
            fputs("Keylight: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
