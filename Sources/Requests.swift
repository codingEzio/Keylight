import Foundation
import Darwin
import CryptoKit

struct RequestSettings: Codable, Equatable, Sendable {
    static let effortOptions = ["low", "medium", "high", "xhigh"]
    var projectDirectories: [String] = []
    var queueFolder = ""
    var pinnedProjects: [String] = []
    var model = "gpt-6.1-terra"
    var reasoningEffort = "high"
    var permissionsProfile = "Development"

    private enum CodingKeys: String, CodingKey { case projectDirectories, queueFolder, pinnedProjects, model, reasoningEffort, permissionsProfile }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectDirectories = try c.decodeIfPresent([String].self, forKey: .projectDirectories) ?? projectDirectories
        queueFolder = try c.decodeIfPresent(String.self, forKey: .queueFolder) ?? queueFolder
        pinnedProjects = try c.decodeIfPresent([String].self, forKey: .pinnedProjects) ?? pinnedProjects
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? model
        reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? reasoningEffort
        permissionsProfile = try c.decodeIfPresent(String.self, forKey: .permissionsProfile) ?? permissionsProfile
    }

    func validate() throws {
        func absolutePath(_ value: String) -> Bool {
            value.hasPrefix("/") && value.utf8.count <= 4096 &&
                !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
        guard queueFolder.isEmpty || absolutePath(queueFolder),
              projectDirectories.count <= 64, Set(projectDirectories).count == projectDirectories.count,
              projectDirectories.allSatisfy(absolutePath), pinnedProjects.count <= 500,
              Set(pinnedProjects).count == pinnedProjects.count,
              pinnedProjects.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }),
              !model.isEmpty, model.utf8.count <= 128,
              model.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.")).contains($0) }),
              !permissionsProfile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, permissionsProfile.utf8.count <= 128,
              !permissionsProfile.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              Self.effortOptions.contains(reasoningEffort) else { throw ConfigError.invalid }
    }
}

// The serialized shape also reads project selections from existing drafts.
struct CatalogProject: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    let category: String
    let paths: [String]
}
struct LocalProject: Codable, Identifiable, Sendable {
    let project: CatalogProject
    let path: String?
    var id: String { project.id + "|" + (path ?? "") }
}

enum ProjectCatalog {
    static func scan(_ settings: RequestSettings) -> [LocalProject] {
        let fs = FileManager.default
        var seen = Set<String>()
        let projects = settings.projectDirectories.compactMap { directory -> LocalProject? in
            let url = URL(fileURLWithPath: directory).resolvingSymlinksInPath().standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fs.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  fs.isReadableFile(atPath: url.path), seen.insert(url.path).inserted else { return nil }
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            let id = "local-" + SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined()
            return LocalProject(project: CatalogProject(id: id, name: name, summary: "", category: "local", paths: [url.path]), path: url.path)
        }
        let pins = Dictionary(uniqueKeysWithValues: settings.pinnedProjects.enumerated().map { ($1, $0) })
        return projects.sorted {
            let a = pins[$0.project.id] ?? Int.max, b = pins[$1.project.id] ?? Int.max
            if a != b { return a < b }
            let order = $0.project.name.localizedStandardCompare($1.project.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    static func matching(_ query: String, in projects: [LocalProject]) -> [LocalProject] {
        guard !query.isEmpty else { return projects }
        return projects.filter { $0.project.name.localizedStandardContains(query) || ($0.path ?? "").localizedStandardContains(query) }
    }
}

// Caller owns the private parent directory and any lock. Publish only after fsync.
func privateAtomicWrite(_ data: Data, to destination: URL) throws {
    let temporary = destination.deletingLastPathComponent().appendingPathComponent(".keylight-" + UUID().uuidString)
    let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { throw ConfigError.io("Cannot create request file.") }
    defer { close(fd); unlink(temporary.path) }
    try ConfigStore.requireNoACL(fd)
    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
    guard fsync(fd) == 0, rename(temporary.path, destination.path) == 0 else { throw ConfigError.io("Cannot persist request file.") }
    try syncRequestDirectory(destination.deletingLastPathComponent())
}
func syncRequestDirectory(_ url: URL) throws {
    let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw ConfigError.io("Cannot open request directory.") }; defer { close(fd) }
    guard fsync(fd) == 0 else { throw ConfigError.io("Cannot persist request directory.") }
}

struct DevelopmentRequest: Codable, Sendable {
    let id: UUID
    let createdAt: Date
    let timeZoneIdentifier: String
    let projectID: String?
    let projectName: String?
    let projectPath: String?
    let model: String
    let reasoningEffort: String
    // Missing in requests saved before permission presets were supported.
    let permissionsProfile: String?
    let text: String
    func appending(_ addition: String) throws -> DevelopmentRequest {
        guard !addition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ConfigError.io("Enter a request of up to 1 MB.") }
        let body = text + "\n\n" + addition
        guard body.utf8.count <= 1_000_000 else { throw ConfigError.io("Enter a request of up to 1 MB.") }
        return DevelopmentRequest(copying: self, text: body)
    }
    private init(copying original: DevelopmentRequest, text: String) {
        id = original.id; createdAt = original.createdAt; timeZoneIdentifier = original.timeZoneIdentifier
        projectID = original.projectID; projectName = original.projectName; projectPath = original.projectPath
        model = original.model; reasoningEffort = original.reasoningEffort; permissionsProfile = original.permissionsProfile
        self.text = text
    }
    init(text: String, project: LocalProject?, settings: RequestSettings, id: UUID = UUID(), createdAt: Date = Date()) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 1_000_000 else { throw ConfigError.io("Enter a request of up to 1 MB.") }
        try settings.validate()
        if let project, project.path == nil { throw ConfigError.io("This project has no local checkout.") }
        self.id = id; self.createdAt = createdAt; self.timeZoneIdentifier = TimeZone.current.identifier; self.projectID = project?.project.id; self.projectName = project?.project.name; self.projectPath = project?.path
        self.model = settings.model; self.reasoningEffort = settings.reasoningEffort; self.permissionsProfile = settings.permissionsProfile; self.text = text
    }
    var folderName: String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: timeZoneIdentifier); format.dateFormat = "yyyy-MM-dd_HHmmss"
        return format.string(from: createdAt) + "-" + id.uuidString.lowercased()
    }
    var data: Data {
        func value(_ string: String?) -> String { guard let string else { return "null" }; return String(decoding: try! JSONEncoder().encode(string), as: UTF8.self) }
        let format = ISO8601DateFormatter(); format.timeZone = TimeZone(identifier: timeZoneIdentifier)
        let preset = permissionsProfile.map { "permission_profile: \(value($0))\n" } ?? ""
        let header = "---\nschema: keylight.request/v1\nid: \(value(id.uuidString.lowercased()))\ncreated_at: \(value(format.string(from: createdAt)))\nproject_id: \(value(projectID))\nproject_name: \(value(projectName))\nproject_path: \(value(projectPath))\nmodel: \(value(model))\nreasoning_effort: \(value(reasoningEffort))\n\(preset)---\n\n"
        return Data((header + text).utf8)
    }
}
struct RequestReceipt: Codable, Sendable { let id: String; let file: String }
enum RequestQueue {
    static func save(_ request: DevelopmentRequest, folder: String) throws -> RequestReceipt {
        guard folder.hasPrefix("/") else { throw ConfigError.io("Choose a request folder in Settings.") }
        let root = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try ConfigStore.requirePrivateDirectory(root)
        let fd = open(root.appendingPathComponent(".queue.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw ConfigError.io("Cannot lock request folder.") }; defer { flock(fd, LOCK_UN); close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw ConfigError.io("Cannot lock request folder.") }
        let destination = root.appendingPathComponent(request.folderName, isDirectory: true)
        let file = destination.appendingPathComponent("request.md")
        let data = request.data
        // Retrying the same request ID confirms its existing file, never duplicates it.
        if FileManager.default.fileExists(atPath: destination.path) {
            guard try Data(contentsOf: file) == data else { throw ConfigError.io("Request ID already exists with different content.") }
        } else {
            let staging = root.appendingPathComponent(".pending-" + request.id.uuidString, isDirectory: true)
            if !FileManager.default.fileExists(atPath: staging.path) {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            try ConfigStore.requirePrivateDirectory(staging)
            let stagedFile = staging.appendingPathComponent("request.md")
            if FileManager.default.fileExists(atPath: stagedFile.path), try Data(contentsOf: stagedFile) != data { throw ConfigError.io("Pending request has different content.") }
            try privateAtomicWrite(data, to: staging.appendingPathComponent("request.md"))
            guard try Data(contentsOf: staging.appendingPathComponent("request.md")) == data else { throw ConfigError.io("Request readback failed.") }
            try FileManager.default.moveItem(at: staging, to: destination)
        }
        try syncRequestDirectory(root)
        guard try Data(contentsOf: file) == data else { throw ConfigError.io("Request readback failed.") }
        return RequestReceipt(id: request.id.uuidString.lowercased(), file: file.path)
    }
}
