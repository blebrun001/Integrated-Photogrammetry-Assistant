import Foundation

enum DVDecision: String, Codable, CaseIterable {
    case ready = "Ready"
    case duplicate = "Verified duplicate"
    case unverified = "Same path & size"
    case conflict = "Conflict"
    case excluded = "Excluded"
    case uploaded = "Uploaded"
    case failed = "Failed"
    var localized: String { NSLocalizedString(rawValue, comment: "Dataverse decision") }
}

struct DVRow: Identifiable, Codable {
    let path: String
    let relative: String
    let size: Int64
    let modified: Date
    var decision: DVDecision
    var detail = ""
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var directory: String? {
        let dir = (relative as NSString).deletingLastPathComponent
        return dir.isEmpty ? nil : dir
    }
    var pending: Bool { decision == .ready || decision == .failed }

    func validate() throws {
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
        guard attributes.isRegularFile == true, let bytes = attributes.fileSize, Int64(bytes) == size,
              attributes.contentModificationDate == modified else {
            throw DVError.serverError("Source changed. Analyze the selection again.")
        }
    }
}

struct DVSession: Codable, Identifiable {
    let id: UUID
    let server: URL
    let pid: String
    let sources: [UploadItem]
    let verify: Bool
    var rows: [DVRow]
    var updated = Date()
    var status: Status = .analyzed
    enum Status: String, Codable {
        case analyzed = "Analyzed"
        case interrupted = "Interrupted"
        case paused = "Paused"
        case cancelled = "Cancelled"
        case finished = "Finished"
        case errors = "Finished with errors"
        var localized: String { NSLocalizedString(rawValue, comment: "Dataverse transfer status") }
    }

    var remaining: Int { rows.lazy.filter(\.pending).count }
    var summary: String {
        DVDecision.allCases.compactMap { kind in
            let count = rows.lazy.filter { $0.decision == kind }.count
            return count == 0 ? nil : "\(kind.localized) \(count)"
        }.joined(separator: "  ·  ")
    }
}

struct DVHistory {
    var directory = URL.applicationSupportDirectory.appending(path: "IPA/Dataverse")

    func save(_ session: DVSession) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(session.id.uuidString + ".json")
        try JSONEncoder().encode(session).write(to: file, options: .atomic)
    }

    func load() throws -> [DVSession] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            try? JSONDecoder().decode(DVSession.self, from: Data(contentsOf: file))
        }.sorted { $0.updated > $1.updated }
    }
}
