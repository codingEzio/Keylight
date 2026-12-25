import Foundation

enum AppClassification {
    static func backgroundOnly(bundle: Bundle?) -> Bool {
        (bundle?.infoDictionary?["LSBackgroundOnly"] as? NSNumber)?.boolValue ?? false
    }

    static func backgroundOnly(path: String) -> Bool {
        backgroundOnly(bundle: Bundle(url: URL(fileURLWithPath: path)))
    }

    static func isParallelsApp(bundle: Bundle?) -> Bool {
        bundle?.bundleIdentifier?.hasPrefix("com.parallels.winapp.") == true
    }

    static func isParallelsApp(path: String) -> Bool {
        isParallelsApp(bundle: Bundle(url: URL(fileURLWithPath: path)))
    }

    static func installerName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let pattern = "(^|[^a-z])(install|installer)([^a-z]|$)|^setup([^a-z]|$)"
        return lower.hasPrefix("install")
            || lower.hasPrefix("setup")
            || lower.range(of: pattern, options: .regularExpression) != nil
            || lower.contains("安装")
            || lower.contains("安裝")
    }
}
