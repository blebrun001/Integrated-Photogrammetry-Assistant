// Safely rename model files and their OBJ/MTL references.
import Foundation

public class OBJRenamer {
    public init() {}

    private let directives: Set<String> = ["mtllib", "usemtl", "newmtl", "map_ka", "map_kd", "map_ks", "map_ke", "map_ns", "map_d", "map_bump", "bump", "disp", "decal", "refl", "norm"]

    private func validate(_ folder: URL, _ oldName: String, _ newName: String) throws {
        guard !oldName.isEmpty, oldName != newName,
              !newName.contains("/"), !newName.contains(":"), newName != ".", newName != ".." else {
            throw RenameError.invalidName
        }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory), directory.boolValue else {
            throw RenameError.invalidFolder
        }
    }

    private enum RenameError: LocalizedError {
        case invalidName, invalidFolder, collision(String), unreadable(String), ambiguousTexture(String)
        var errorDescription: String? {
            switch self {
            case .invalidName: return "Enter different names; the old name cannot be empty and the new name cannot contain path separators."
            case .invalidFolder: return "Select an existing folder."
            case .collision(let path): return "Name collision: \(path)"
            case .unreadable(let path): return "Cannot read folder: \(path)"
            case .ambiguousTexture(let path): return "Texture reference with options requires manual review: \(path)"
            }
        }
    }

    private func renamed(_ name: String, _ old: String, _ new: String) -> String {
        name.replacingOccurrences(of: old, with: new)
    }

    // Preflight each directory before making any changes, including case-insensitive collisions.
    public func preview(in folder: URL, oldName: String, newName: String) throws -> [String] {
        try validate(folder, oldName, newName)
        let fm = FileManager.default
        var changes: [String] = []
        func scan(_ directory: URL) throws {
            let items = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
            var names = Set<String>()
            for item in items {
                let target = renamed(item.lastPathComponent, oldName, newName)
                guard !target.isEmpty, target != ".", target != ".." else { throw RenameError.invalidName }
                guard names.insert(target.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))).inserted else { throw RenameError.collision(item.path) }
                if target != item.lastPathComponent { changes.append("\(item.path) → \(target)") }
                let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true { throw RenameError.unreadable("Symbolic link: \(item.path)") }
                if values.isDirectory == true { try scan(item) }
                else if ["obj", "mtl"].contains(item.pathExtension.lowercased()) {
                    let content = try String(contentsOf: item, encoding: .utf8)
                    if item.pathExtension.lowercased() == "mtl" {
                        for line in content.components(separatedBy: "\n") {
                            let fields = line.trimmingCharacters(in: .whitespaces).split(maxSplits: 1, whereSeparator: \.isWhitespace)
                            guard fields.count == 2, directives.contains(fields[0].lowercased()),
                                  fields[0].lowercased() != "newmtl" else { continue }
                            let body = String(fields[1]).components(separatedBy: "#")[0]
                            if body.trimmingCharacters(in: .whitespaces).hasPrefix("-"),
                               let last = body.range(of: #"\S+\s*$"#, options: .regularExpression),
                               body[..<last.lowerBound].contains(oldName) { throw RenameError.ambiguousTexture(item.path) }
                        }
                    }
                    if updatedReferences(content, old: oldName, new: newName) != content { changes.append("Update references: \(item.path)") }
                }
            }
        }
        try scan(folder)
        let rootName = renamed(folder.lastPathComponent, oldName, newName)
        guard !rootName.isEmpty, rootName != ".", rootName != ".." else { throw RenameError.invalidName }
        if rootName != folder.lastPathComponent {
            let target = folder.deletingLastPathComponent().appendingPathComponent(rootName)
            if fm.fileExists(atPath: target.path) { throw RenameError.collision(target.path) }
            changes.append("\(folder.path) → \(rootName)")
        }
        return changes
    }

    private func updatedReferences(_ content: String, old: String, new: String) -> String {
        // Preserve geometry, indices, comments and line endings byte-for-byte.
        content.components(separatedBy: "\n").map { line in
            let prefix = line.prefix { $0 == " " || $0 == "\t" }
            let rest = line.dropFirst(prefix.count)
            let keyword = rest.prefix { !$0.isWhitespace }
            guard directives.contains(keyword.lowercased()), rest.count > keyword.count else { return line }
            let body = rest.dropFirst(keyword.count)
            let parts = body.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let raw = String(parts[0])
            var value = raw
            if keyword.lowercased().hasPrefix("map_") || ["bump", "disp", "decal", "refl", "norm"].contains(keyword.lowercased()) {
                // Texture options may contain numbers; only change the final path token.
                if raw.trimmingCharacters(in: .whitespaces).hasPrefix("-") {
                    if let range = raw.range(of: #"\S+\s*$"#, options: .regularExpression) {
                        value.replaceSubrange(range, with: raw[range].replacingOccurrences(of: old, with: new))
                    }
                } else {
                    value = raw.replacingOccurrences(of: old, with: new)
                }
            } else {
                value = raw.replacingOccurrences(of: old, with: new)
            }
            return String(prefix) + keyword + value + (parts.count > 1 ? "#" + parts[1] : "")
        }.joined(separator: "\n")
    }

    public func renameModels(in folder: URL, oldName: String, newName: String) -> [String] {
        let fm = FileManager.default
        var stage: URL?
        do {
            let changes = try preview(in: folder, oldName: oldName, newName: newName)
            guard !changes.isEmpty else { return ["No changes."] }
            let parent = folder.deletingLastPathComponent()
            let staged = parent.appendingPathComponent(".ipa-rename-" + UUID().uuidString)
            stage = staged
            try fm.copyItem(at: folder, to: staged)
            func process(_ directory: URL) throws {
                let items = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [])
                // Move through unique temporary names so swaps and case-only changes work.
                var moves: [(URL, URL)] = []
                for item in items {
                    if try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true { try process(item) }
                    else if ["obj", "mtl"].contains(item.pathExtension.lowercased()) {
                        let content = try String(contentsOf: item, encoding: .utf8)
                        let updated = updatedReferences(content, old: oldName, new: newName)
                        if updated != content { try updated.write(to: item, atomically: true, encoding: .utf8) }
                    }
                    let name = renamed(item.lastPathComponent, oldName, newName)
                    if name != item.lastPathComponent {
                        let temp = directory.appendingPathComponent(".ipa-rename-" + UUID().uuidString)
                        try fm.moveItem(at: item, to: temp)
                        moves.append((temp, directory.appendingPathComponent(name)))
                    }
                }
                for (source, target) in moves { try fm.moveItem(at: source, to: target) }
            }
            try process(staged)
            let backup = parent.appendingPathComponent(folder.lastPathComponent + "-backup-" + UUID().uuidString)
            let target = parent.appendingPathComponent(renamed(folder.lastPathComponent, oldName, newName))
            try fm.moveItem(at: folder, to: backup)
            do { try fm.moveItem(at: staged, to: target); stage = nil }
            catch {
                do { try fm.moveItem(at: backup, to: folder) }
                catch { return ["Rename failed. Restore the original folder from \(backup.path): \(error.localizedDescription)"] }
                throw error
            }
            return changes + ["Original backup: \(backup.path)"]
        } catch {
            if let stage { try? fm.removeItem(at: stage) }
            return ["Rename failed: \(error.localizedDescription)"]
        }
    }
}
