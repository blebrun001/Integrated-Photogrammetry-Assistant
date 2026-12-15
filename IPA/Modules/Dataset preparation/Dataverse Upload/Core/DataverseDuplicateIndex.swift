import Foundation

struct DataverseDuplicateIndex {
    private let byPath: [String: [DVExistingFile]]

    init(files: [DVExistingFile]) {
        byPath = Dictionary(grouping: files) {
            Self.pathKey(directoryLabel: $0.directoryLabel, filename: $0.filename)
        }
    }

    static func pathKey(directoryLabel: String?, filename: String) -> String {
        let dir = (directoryLabel ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return (dir.isEmpty ? filename : "\(dir)/\(filename)").lowercased()
    }

    func classify(_ file: DVRow, verify: Bool) throws -> DVDecision {
        guard let matches = byPath[file.relative.lowercased()] else { return .ready }
        guard matches.count == 1, let remote = matches.first, remote.filesize == file.size else {
            return .conflict
        }
        guard verify, let expected = remote.checksum, !expected.isEmpty else { return .unverified }
        let hash: String
        switch remote.checksumType?.lowercased().replacingOccurrences(of: "-", with: "") {
        case "sha256": hash = try FileHasher.sha256(of: file.url)
        case "sha1": hash = try FileHasher.sha1(of: file.url)
        case "md5": hash = try FileHasher.md5(of: file.url)
        default: return .unverified
        }
        return hash == expected.lowercased() ? .duplicate : .conflict
    }
}
