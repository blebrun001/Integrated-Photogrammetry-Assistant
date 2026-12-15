//  Networking client that talks to the Dataverse API, covering direct upload
//  initialization, S3 PUTs, multipart fallbacks, and draft file enumeration.
import Foundation

// MARK: - Protocol (to simplify dependency injection and testing)
protocol DVClient {
    init(server: URL, apiKey: String)
    var server: URL { get }
    var apiKey: String { get }

    func requestDirectUploadInit(persistentId: String,
                                 fileSize: Int64,
                                 fileName: String?,
                                 mime: String?) async throws -> DVDirectInitResponse

    func putFileToS3(preSignedURL: URL,
                     headers: [String:String]?,
                     fileURL: URL) async throws

    func putParts(_ info: DVDirectInitData, file: URL, size: Int64, progress: @escaping (String) -> Void) async throws

    func finalizeDirectUpload(persistentId: String,
                              payload: DVFinalizeRequest) async throws

    /// Server-side multipart fallback streamed through the Dataverse API.
    func uploadMultipart(persistentId: String,
                         fileURL: URL,
                         directoryLabel: String?,
                         log: @escaping (String) -> Void,
                         progress: @escaping (String) -> Void,
                         shouldCancel: @escaping () -> Bool) async throws

    /// Fetch the list of files already present in the draft version to avoid duplicates.
    func listDraftFiles(persistentId: String) async throws -> [DVExistingFile]
}

// MARK: - Errors
enum DVError: Error, LocalizedError {
    case badStatusCode(Int)
    case serverError(String)
    case decodingError(Error)
    case invalidServerURL
    case notOKStatus(String)
    case initDidNotReturnURL
    case networkError(Int, String)

    var errorDescription: String? {
        switch self {
        case .badStatusCode(let c): return "HTTP \(c)"
        case .serverError(let s):   return NSLocalizedString(s, comment: "Dataverse error")
        case .decodingError(let e): return String(format: NSLocalizedString("JSON decoding failed: %@", comment: "Dataverse error"), e.localizedDescription)
        case .invalidServerURL:     return NSLocalizedString("Invalid server URL", comment: "Dataverse error")
        case .notOKStatus(let s):   return String(format: NSLocalizedString("API status not OK: %@", comment: "Dataverse error"), s)
        case .initDidNotReturnURL:  return NSLocalizedString("Direct-upload init did not provide a URL", comment: "Dataverse error")
        case .networkError(let c, let s): return String(format: NSLocalizedString("Network error (%lld): %@", comment: "Dataverse error"), Int64(c), s)
        }
    }
}

// MARK: - Models for the existing draft file listing
struct DVExistingFile: Hashable {
    let filename: String
    let directoryLabel: String?
    let filesize: Int64?
    let checksum: String?
    let checksumType: String?
}

// MARK: - Concrete client
struct DataverseClient: DVClient {
    let server: URL
    let apiKey: String

    let session: URLSession

    init(server: URL, apiKey: String) {
        self.init(server: server, apiKey: apiKey, session: .shared)
    }

    init(server: URL, apiKey: String, session: URLSession) {
        self.server = server
        self.apiKey = apiKey
        self.session = session
    }

    private func checked(_ response: URLResponse) throws -> HTTPURLResponse {
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard let http = response as? HTTPURLResponse, (200...299).contains(code) else {
            throw DVError.badStatusCode(code)
        }
        return http
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(apiKey, forHTTPHeaderField: "X-Dataverse-key")
        let (data, response) = try await session.data(for: request, delegate: DataverseRedirectPolicy())
        _ = try checked(response)
        return data
    }

    /// Step 1: request the direct-upload presigned URL.
    func requestDirectUploadInit(persistentId: String,
                                 fileSize: Int64,
                                 fileName: String?,
                                 mime: String?) async throws -> DVDirectInitResponse {
        let url = try DataverseAPI.directUploadURL(server: server,
                                                   persistentId: persistentId,
                                                   fileSize: fileSize,
                                                   fileName: fileName,
                                                   mime: mime)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await send(req)
        let out = try JSONDecoder().decode(DVDirectInitResponse.self, from: data)
        guard out.status.uppercased() == "OK" else { throw DVError.notOKStatus(out.status) }
        return out
    }

    /// Step 2: upload the file directly to the storage provider using the presigned URL.
    func putFileToS3(preSignedURL: URL,
                     headers: [String:String]?,
                     fileURL: URL) async throws {
        var req = URLRequest(url: preSignedURL)
        req.httpMethod = "PUT"
        if let h = headers {
            for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
        } else {
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        let size = try fileSize(at: fileURL)
        req.setValue(String(size), forHTTPHeaderField: "Content-Length")

        if req.value(forHTTPHeaderField: "x-amz-tagging") == nil {
            req.setValue("dv-state=temp", forHTTPHeaderField: "x-amz-tagging")
        }
        let (_, response) = try await session.upload(for: req, fromFile: fileURL)
        _ = try checked(response)
    }

    // Only Dataverse control endpoints may receive the API key.
    private func controlURL(_ raw: String?) throws -> URL {
        guard let raw, !raw.isEmpty, let url = URL(string: raw, relativeTo: server)?.absoluteURL,
              url.scheme == server.scheme, url.host == server.host, url.port == server.port,
              url.user == nil, url.password == nil else { throw DVError.invalidServerURL }
        return url
    }

    func putParts(_ info: DVDirectInitData, file: URL, size: Int64,
                  progress: @escaping (String) -> Void) async throws {
        do {
            let complete = try controlURL(info.complete)
            guard let urls = info.urls, let length = info.partSize, length > 0, size > 0,
                  urls.count == 1 + (size - 1) / Int64(length) else {
                throw DVError.serverError("Invalid multipart size or part count")
            }
            let source = try FileHandle(forReadingFrom: file)
            defer { try? source.close() }
            var tags: [String: String] = [:]
            var remaining = size
            for number in 1...urls.count {
                try Task.checkCancellation()
                let key = String(number)
                guard let raw = urls[key], let url = URL(string: raw),
                      url.host != nil, url.scheme == "https" || url.scheme == "http" else {
                    throw DVError.initDidNotReturnURL
                }
                progress(String(format: NSLocalizedString("Part %lld / %lld", comment: "Transfer progress"), Int64(number), Int64(urls.count)))
                let count = min(Int64(length), remaining)
                let part = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: part) }
                try Self.copyPart(source, length: count, to: part)
                var request = URLRequest(url: url)
                request.httpMethod = "PUT"
                request.allHTTPHeaderFields = info.headers
                request.setValue("dv-state=temp", forHTTPHeaderField: "x-amz-tagging")
                request.setValue(String(count), forHTTPHeaderField: "Content-Length")
                let (_, response) = try await session.upload(for: request, fromFile: part)
                guard let tag = try checked(response).value(forHTTPHeaderField: "ETag"), !tag.isEmpty else {
                    throw DVError.serverError(String(format: NSLocalizedString("Missing ETag for part %lld", comment: "Dataverse error"), Int64(number)))
                }
                tags[key] = tag
                remaining -= count
            }
            try Task.checkCancellation()
            var request = URLRequest(url: complete)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(tags)
            _ = try await send(request)
        } catch {
            if let abort = try? controlURL(info.abort) {
                // A cancelled parent must still release the remote multipart upload.
                await Task.detached {
                    var request = URLRequest(url: abort, timeoutInterval: 15)
                    request.httpMethod = "DELETE"
                    _ = try? await send(request)
                }.value
            }
            throw error
        }
    }

    // Spool one part at a time so memory usage stays bounded even for multi-GB parts.
    static func copyPart(_ source: FileHandle, length: Int64, to file: URL) throws {
        try Data().write(to: file, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var left = length
        while left > 0 {
            try Task.checkCancellation()
            guard let data = try source.read(upToCount: min(1 << 20, Int(left))), !data.isEmpty else {
                throw DVError.serverError("File truncated during transfer")
            }
            try output.write(contentsOf: data)
            left -= Int64(data.count)
        }
    }

    func finalizeDirectUpload(persistentId: String, payload: DVFinalizeRequest) async throws {
        var req = URLRequest(url: try DataverseAPI.finalizeURL(server: server, persistentId: persistentId))
        req.httpMethod = "POST"
        let boundary = "dv-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"jsonData\"\r\n\r\n".utf8)
        body.append(try JSONEncoder().encode(payload))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        req.httpBody = body
        _ = try await send(req)
    }

    func listDraftFiles(persistentId: String) async throws -> [DVExistingFile] {
        let url = try DataverseAPI.listFilesURL(server: server, persistentId: persistentId)
        do {
            return try await DataverseAPI.parseDraftFilesResponse(send(URLRequest(url: url)))
        } catch DVError.badStatusCode(404) {
            // A published dataset may not have a draft yet.
            let latest = try DataverseAPI.listFilesURL(server: server, persistentId: persistentId, latest: true)
            return try await DataverseAPI.parseDraftFilesResponse(send(URLRequest(url: latest)))
        }
    }

    // MARK: - Multipart fallback streamed to the server
    func uploadMultipart(persistentId: String,
                         fileURL: URL,
                         directoryLabel: String?,
                         log: @escaping (String) -> Void,
                         progress: @escaping (String) -> Void,
                         shouldCancel: @escaping () -> Bool) async throws {
        let uploadURL = try DataverseAPI.multipartUploadURL(server: server, persistentId: persistentId)
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 60 * 60 * 6

        let boundary = "----dv-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("100-continue", forHTTPHeaderField: "Expect")
        req.setValue("close", forHTTPHeaderField: "Connection")

        let fileSz = try fileSize(at: fileURL)
        let parts = MultipartBodyStream.parts(boundary: boundary,
                                               fileName: fileURL.lastPathComponent,
                                               directoryLabel: directoryLabel)
        let contentLength = Int64(parts.head.count) + fileSz + Int64(parts.tail.count)
        req.setValue(String(contentLength), forHTTPHeaderField: "Content-Length")

        let body = try MultipartBodyStream.make(head: parts.head,
                                                fileURL: fileURL,
                                                tail: parts.tail,
                                                log: log,
                                                progress: progress,
                                                shouldCancel: shouldCancel)
        req.httpBodyStream = body.input

        defer { body.input.close() }
        _ = try await send(req)
    }
}

// MARK: - Local helpers

/// Retrieve the file size in bytes.
private func fileSize(at url: URL) throws -> Int64 {
    let attr = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attr[.size] as? NSNumber)?.int64Value ?? 0
}

/// Keep the API key on the configured origin, including when a server redirects a request.
private final class DataverseRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let origin = task.originalRequest?.url, let target = request.url,
              origin.scheme == target.scheme, origin.host == target.host, origin.port == target.port else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
