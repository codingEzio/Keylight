import Foundation

/// Where an app lives relative to standard macOS application folders.
enum AppSource: Equatable {
    case common
    case parallels
    case external(label: String)

    var badgeLabel: String? {
        switch self {
        case .common: return nil
        case .parallels: return "Parallels"
        case .external(let label): return label
        }
    }

    var isParallels: Bool {
        if case .parallels = self { return true }
        return false
    }
}

struct ScannedApp {
    let id: String
    let name: String
    let url: URL
    let visible: Bool
    let backgroundOnly: Bool
    let installerName: Bool
    let source: AppSource
}

struct ExtraAppFolder: Identifiable, Equatable {
    let path: String
    let label: String
    var id: String { path }
}

/// Shared app discovery and classification used by both the GUI and CLI.
enum AppScanner {
    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func commonFolders(home: String = NSHomeDirectory()) -> [String] {
        [
            "/Applications",
            "/System/Applications",
            "/System/Cryptexes/App/System/Applications",
            "\(home)/Applications",
        ]
    }

    static func isCommonFolder(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let canonical = canonicalPath(path)
        return commonFolders(home: home).map(canonicalPath).contains { root in
            canonical == root || canonical.hasPrefix(root + "/")
        }
    }

    static func classifySource(
        resolvedPath: String,
        isParallels: Bool,
        home: String = NSHomeDirectory()
    ) -> AppSource {
        if isParallels { return .parallels }
        let canonical = canonicalPath(resolvedPath)
        if canonical.hasPrefix("/System/Library/CoreServices/Applications/") {
            return .external(label: "CoreServices")
        }
        if isCommonFolder(canonical, home: home) {
            return .common
        }
        let genericSegments: Set<String> = [
            "mac-arm64", "mac-x64", "arm64", "x64", "x86_64", "universal",
            "release", "debug", "dist", "build", "out", "bin", "apps", "desktop",
        ]
        var dir = URL(fileURLWithPath: canonical).deletingLastPathComponent()
        var label = ""
        while dir.path != "/" && dir.path != home {
            let candidate = dir.lastPathComponent.replacingOccurrences(of: ".localized", with: "")
            if !candidate.isEmpty && !genericSegments.contains(candidate.lowercased()) {
                label = candidate
                break
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return .external(label: label.isEmpty ? "Other" : label)
    }

    /// Scans configured folders once, returning apps and any unreadable roots.
    static func scan(
        folders: [String],
        excluded: [String],
        home: String = NSHomeDirectory(),
        includeExcluded: Bool = true
    ) -> (apps: [ScannedApp], unavailable: [String]) {
        let fs = FileManager.default
        let excludedSet = Set(excluded.map(canonicalPath))
        var apps: [ScannedApp] = []
        var seen = Set<String>()
        var unavailable: [String] = []

        for path in folders {
            if KeylightConfig.missingOptionalDefaultFolder(path, home: home) { continue }
            var isDirectory: ObjCBool = false
            guard fs.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  fs.isReadableFile(atPath: path),
                  let enumerator = fs.enumerator(
                    at: URL(fileURLWithPath: path),
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsPackageDescendants],
                    errorHandler: { _, _ in
                        if !unavailable.contains(path) { unavailable.append(path) }
                        return true
                    }
                  ) else {
                if !unavailable.contains(path) { unavailable.append(path) }
                continue
            }

            for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                let resolved = canonicalPath(url.path)
                guard seen.insert(resolved).inserted else { continue }
                let visible = !excludedSet.contains(resolved)
                guard visible || includeExcluded else { continue }

                let name = fs.displayName(atPath: resolved).replacingOccurrences(of: ".app", with: "")
                let bundle = Bundle(url: URL(fileURLWithPath: resolved))
                let background = AppClassification.backgroundOnly(bundle: bundle)
                let parallels = AppClassification.isParallelsApp(bundle: bundle)
                let source = classifySource(resolvedPath: resolved, isParallels: parallels, home: home)
                apps.append(ScannedApp(
                    id: resolved,
                    name: name,
                    url: url,
                    visible: visible,
                    backgroundOnly: background,
                    installerName: AppClassification.installerName(name),
                    source: source
                ))
            }
        }

        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (apps, unavailable)
    }

    /// Scans executable regular files directly inside the optional scripts folder.
    static func scanScripts(at path: String) -> (items: [(name: String, url: URL)], failed: Bool) {
        guard !path.isEmpty else { return ([], false) }
        let fs = FileManager.default
        do {
            let urls = try fs.contentsOfDirectory(
                at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let items = urls.compactMap { url -> (String, URL)? in
                let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                guard isFile, fs.isExecutableFile(atPath: url.path) else { return nil }
                return (url.deletingPathExtension().lastPathComponent, url)
            }
            return (items, false)
        } catch {
            return ([], true)
        }
    }

    /// Finds well-known non-common app folders that actually contain `.app` bundles
    /// without relying on Spotlight (which may be disabled).
    static func discoverExtraFolders(
        current: [String],
        home: String = NSHomeDirectory()
    ) -> [ExtraAppFolder] {
        let existing = Set(current.map(canonicalPath))
        let candidates: [(path: String, label: String, deep: Bool)] = [
            ("/System/Library/CoreServices/Applications", "CoreServices", false),
            ("/Applications/Setapp", "Setapp", false),
            ("\(home)/Applications (Parallels)", "Parallels", true),
            ("\(home)/Downloads", "Downloads", false),
            ("\(home)/Desktop", "Desktop", false),
            ("\(home)/Tools", "Tools", true),
        ]
        let fs = FileManager.default
        return candidates.compactMap { candidate in
            let canonical = canonicalPath(candidate.path)
            guard !existing.contains(canonical) else { return nil }
            var isDirectory: ObjCBool = false
            guard fs.fileExists(atPath: canonical, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  fs.isReadableFile(atPath: canonical),
                  containsApp(at: canonical, deep: candidate.deep) else {
                return nil
            }
            return ExtraAppFolder(path: candidate.path, label: candidate.label)
        }
    }

    private static func containsApp(at path: String, deep: Bool) -> Bool {
        let fs = FileManager.default
        let root = URL(fileURLWithPath: path)
        if !deep {
            guard let items = try? fs.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                return false
            }
            return items.contains { $0.pathExtension.lowercased() == "app" }
        }
        guard let enumerator = fs.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsPackageDescendants, .skipsHiddenFiles]
        ) else {
            return false
        }
        for case let url as URL in enumerator {
            if url.pathExtension.lowercased() == "app" { return true }
        }
        return false
    }
}
