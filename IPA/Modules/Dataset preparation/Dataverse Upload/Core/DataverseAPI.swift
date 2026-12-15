//  DataverseAPI.swift
//  Helper utilities for constructing Dataverse endpoints and parsing responses.

import Foundation

enum DataverseAPI {
    static func directUploadURL(server: URL,
                                persistentId: String,
                                fileSize: Int64,
                                fileName: String?,
                                mime: String?) throws -> URL {
        guard var comps = URLComponents(url: server.appendingPathComponent("/api/datasets/:persistentId/uploadurls"),
                                        resolvingAgainstBaseURL: false) else {
            throw DVError.invalidServerURL
        }
        var query: [URLQueryItem] = [
            .init(name: "persistentId", value: persistentId),
            .init(name: "size", value: String(fileSize))
        ]
        if let fileName { query.append(.init(name: "filename", value: fileName)) }
        if let mime { query.append(.init(name: "mimeType", value: mime)) }
        comps.queryItems = query
        guard let url = comps.url else { throw DVError.invalidServerURL }
        return url
    }

    static func finalizeURL(server: URL, persistentId: String) throws -> URL {
        let url = server.appendingPathComponent("api/datasets/:persistentId/add")
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw DVError.invalidServerURL
        }
        comps.queryItems = [.init(name: "persistentId", value: persistentId)]
        guard let finalURL = comps.url else { throw DVError.invalidServerURL }
        return finalURL
    }

    static func listFilesURL(server: URL, persistentId: String, latest: Bool = false) throws -> URL {
        let version = latest ? ":latest" : ":draft"
        let base = server.appendingPathComponent("api/datasets/:persistentId/versions/\(version)/files")
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: true) else {
            throw DVError.invalidServerURL
        }
        comps.queryItems = [.init(name: "persistentId", value: persistentId)]
        guard let finalURL = comps.url else { throw DVError.invalidServerURL }
        return finalURL
    }

    static func multipartUploadURL(server: URL, persistentId: String) throws -> URL {
        let base = server.appendingPathComponent("api/datasets/:persistentId/add")
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: true) else {
            throw DVError.invalidServerURL
        }
        comps.queryItems = [.init(name: "persistentId", value: persistentId)]
        guard let finalURL = comps.url else { throw DVError.invalidServerURL }
        return finalURL
    }

    static func parseDraftFilesResponse(_ data: Data) throws -> [DVExistingFile] {
        do {
            let response = try JSONDecoder().decode(DVListFilesResponse.self, from: data)
            guard response.status.uppercased() == "OK" else { throw DVError.notOKStatus(response.status) }
            return try response.data.map { item in
                guard let name = item.label ?? item.dataFile.filename, !name.isEmpty else {
                    throw DVError.serverError("Missing filename in Dataverse response")
                }
                return DVExistingFile(
                    filename: name,
                    directoryLabel: item.directoryLabel ?? item.dataFile.directoryLabel,
                    filesize: item.dataFile.filesize,
                    checksum: item.dataFile.checksum?.value,
                    checksumType: item.dataFile.checksum?.type
                )
            }
        } catch let error as DVError {
            throw error
        } catch {
            throw DVError.decodingError(error)
        }
    }
}

// MARK: - Internal response models
struct DVListFilesResponse: Decodable {
    let status: String
    let data: [DVListFileItem]
}
struct DVListFileItem: Decodable {
    let label: String?
    let directoryLabel: String?
    let dataFile: DVListDataFile
}
struct DVListDataFile: Decodable {
    let filename: String?
    let directoryLabel: String?
    let filesize: Int64?
    let checksum: DVListChecksum?
}
struct DVListChecksum: Decodable {
    let type: String?
    let value: String?

    init(from decoder: Decoder) throws {
        let fields = try decoder.singleValueContainer().decode([String: String].self)
        type = fields["type"] ?? fields["@type"]
        value = fields["value"] ?? fields["@value"]
    }
}
