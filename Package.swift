// swift-tools-version: 6.2
import PackageDescription
import Foundation

let webp = ProcessInfo.processInfo.environment["WEBP_PREFIX"] ?? (FileManager.default.fileExists(atPath: "/opt/homebrew/opt/webp") ? "/opt/homebrew/opt/webp" : "/usr/local/opt/webp")
let libraries = ["libwebp", "libsharpyuv"].map { "\(webp)/lib/\($0).a" }
let package = Package(name: "Keylight", platforms: [.macOS(.v26)], targets: [.executableTarget(name: "Keylight", path: "Sources", linkerSettings: [.unsafeFlags(libraries)])], swiftLanguageModes: [.v5])
