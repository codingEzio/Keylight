import Foundation
import Darwin

@main struct RequestsSmoke {
    static func require(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
    static func main() throws {
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent("keylight-requests-" + UUID().uuidString)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        setenv("KEYLIGHT_CONFIG", temporary.appendingPathComponent("settings/config.json").path, 1)
        let root = temporary.appendingPathComponent("Projects")
        let project = root.appendingPathComponent("X-Example")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let other = root.appendingPathComponent("Other")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let alias = root.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: project)
        var settings = RequestSettings()
        settings.projectDirectories = [project.path, other.path, alias.path, root.appendingPathComponent("Missing").path]
        settings.queueFolder = temporary.appendingPathComponent("Queue").path
        let configured = try JSONEncoder().encode(settings)
        let restoredSettings = try JSONDecoder().decode(RequestSettings.self, from: configured)
        require(restoredSettings.projectDirectories == settings.projectDirectories, "explicit directories were not preserved")
        var old = try JSONSerialization.jsonObject(with: configured) as! [String: Any]
        old.removeValue(forKey: "projectDirectories")
        old.removeValue(forKey: "permissionsProfile")
        old["projectRoot"] = root.path
        old["catalogURL"] = "https://example.invalid"
        let migrated = try JSONDecoder().decode(RequestSettings.self, from: JSONSerialization.data(withJSONObject: old))
        require(RequestSettings().projectDirectories.isEmpty && migrated.projectDirectories.isEmpty, "new and migrated settings must require explicit directories")
        require(migrated.queueFolder == settings.queueFolder && migrated.permissionsProfile == "Development", "old settings lost queue or default")
        let choices = ProjectCatalog.matching("Example", in: ProjectCatalog.scan(settings))
        require(choices.count == 1 && choices[0].path == project.path, "scope and canonical directory")
        let all = ProjectCatalog.scan(settings)
        require(all.count == 2, "alias or missing folder was listed")
        settings.pinnedProjects = [choices[0].project.id]
        require(ProjectCatalog.scan(settings).first?.id == choices[0].id, "pin ordering")
        let text = "  修正搜尋 🧩\n\n保留空白與標點。\n"
        let request = try DevelopmentRequest(text: text, project: choices[0], settings: settings)
        require(request.permissionsProfile == "Development", "permission preset missing")
        let restored = try JSONDecoder().decode(DevelopmentRequest.self, from: JSONEncoder().encode(request))
        require(restored.data == request.data && restored.folderName == request.folderName, "restart identity")
        let receipt = try RequestQueue.save(request, folder: settings.queueFolder)
        let data = try Data(contentsOf: URL(fileURLWithPath: receipt.file))
        require(data == request.data && String(decoding: data, as: UTF8.self).hasSuffix(text), "exact request body")
        let fileMode = try fm.attributesOfItem(atPath: receipt.file)[.posixPermissions] as? Int
        let directoryMode = try fm.attributesOfItem(atPath: URL(fileURLWithPath: receipt.file).deletingLastPathComponent().path)[.posixPermissions] as? Int
        require(fileMode == 0o600 && directoryMode == 0o700, "private file permissions")
        let failureLock = NSLock(); var failures = [String]()
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            do { _ = try RequestQueue.save(restored, folder: settings.queueFolder) }
            catch { failureLock.lock(); failures.append(error.localizedDescription); failureLock.unlock() }
        }
        require(failures.isEmpty, "concurrent retry")
        require(try fm.contentsOfDirectory(atPath: settings.queueFolder).filter { !$0.hasPrefix(".") }.count == 1, "no duplicate requests")
        let interrupted = try DevelopmentRequest(text: "recover", project: nil, settings: settings)
        let staging = URL(fileURLWithPath: settings.queueFolder).appendingPathComponent(".pending-" + interrupted.id.uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try privateAtomicWrite(interrupted.data, to: staging.appendingPathComponent("request.md"))
        _ = try RequestQueue.save(interrupted, folder: settings.queueFolder)
        require(!fm.fileExists(atPath: staging.path), "interrupted request recovered")
        let collision = try DevelopmentRequest(text: "changed", project: choices[0], settings: settings, id: request.id, createdAt: request.createdAt)
        do { _ = try RequestQueue.save(collision, folder: settings.queueFolder); fatalError("collision accepted") } catch {}
        require(try Data(contentsOf: URL(fileURLWithPath: receipt.file)) == data, "collision preserved original")
        do { _ = try DevelopmentRequest(text: " \n", project: nil, settings: settings); fatalError("empty accepted") } catch {}
        do { _ = try DevelopmentRequest(text: String(repeating: "a", count: 1_000_001), project: nil, settings: settings); fatalError("oversize accepted") } catch {}
        let blocked = temporary.appendingPathComponent("blocked")
        try Data("file".utf8).write(to: blocked)
        do { _ = try RequestQueue.save(request, folder: blocked.path); fatalError("invalid destination accepted") } catch {}
        print("PASS: local directory scope, pins, exact body, private persistence, restart/concurrent retry, interruption and collision")
    }
}
