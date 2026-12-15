import XCTest
import SwiftUI
@testable import IPA

private final class TestPreferences: SettingsProviding {
    var server = "https://dv.invalid"
    var apiKey = "secret-test-token"
    var persistentId = "doi:10.000/test"
    var excludeRegex = "\\.bak$"
    var useDirectUpload = true
    var resumeOnFailure = true
    var maxRetryAttempts = 2
    var initialBackoffSeconds = 0
    var indexRefreshIntervalSeconds = 60
    var indexRefreshEveryNFiles = 10
    var useChecksumForDuplicates = true
}

private final class DraftTransport: URLProtocol {
    static var requests: [URLRequest] = []
    static var classic = false
    static var single = false
    static var files = "[]"
    static var missingTag = false
    static var failOnce = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var captured = request
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            var bytes = Data()
            while true {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                bytes.append(contentsOf: buffer.prefix(read))
            }
            captured.httpBody = bytes
        }
        Self.requests.append(captured)
        let url = request.url!
        var headers = [String: String]()
        var status = 200
        var body = ""
        switch url.lastPathComponent {
        case "files":
            body = #"{"status":"OK","data":\#(Self.files)}"#
        case "uploadurls":
            body = #"{"status":"OK","data":{"storageIdentifier":"s3:a","partSize":3,"urls":{"2":"https://storage.invalid/two","1":"https://storage.invalid/one"},"complete":"/complete","abort":"/abort"}}"#
            if Self.classic { status = 400 }
            if Self.single {
                body = #"{"status":"OK","data":{"storageIdentifier":"s3:a","url":"https://storage.invalid/one"}}"#
            }
        case "one", "two":
            if !Self.missingTag { headers["ETag"] = url.lastPathComponent }
            if Self.failOnce {
                Self.failOnce = false
                status = 503
            }
        case "complete", "abort", "add": break
        default: status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class DataverseWorkflowTests: XCTestCase {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let prefs = TestPreferences()
    var store: DVHistory { DVHistory(directory: root.appendingPathComponent("history")) }
    var coordinator: UploadCoordinator {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DraftTransport.self]
        let client = DataverseClient(server: URL(string: prefs.server)!, apiKey: prefs.apiKey,
                                     session: URLSession(configuration: config))
        return UploadCoordinator(client: client, settings: prefs, history: store)
    }

    override func setUpWithError() throws {
        DraftTransport.requests = []
        DraftTransport.classic = false
        DraftTransport.single = false
        DraftTransport.files = "[]"
        DraftTransport.missingTag = false
        DraftTransport.failOnce = false
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func source(_ name: String) throws -> UploadItem {
        let file = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: file)
        return UploadItem(path: file.path, bookmark: nil)
    }

    func runPlan(_ plan: DVSession) async throws -> DVSession {
        try await coordinator.transfer(plan, pause: { false }, log: { _ in }, progress: { _, _, _ in })
    }

    func testModelKeepsRelativeTexturePaths() async throws {
        var items = try [source("mesh.obj"), source("Textures/clay.png"), source("materials.mtl")]
        for i in items.indices { items[i].modelRoot = root.path }
        let plan = try await coordinator.analyze(items)
        XCTAssertEqual(Set(plan.rows.map(\.relative)), ["mesh.obj", "Textures/clay.png", "materials.mtl"])
    }

    func testPreflightAndCollisions() async throws {
        DraftTransport.files = #"[{"label":"x","directoryLabel":"a","dataFile":{"filesize":5,"checksum":{"@type":"MD5","@value":"5d41402abc4b2a76b9719d911017c592"}}},{"dataFile":{"filename":"y","filesize":5,"checksum":{"type":"SHA-256","value":"wrong"}}},{"dataFile":{"filename":"z","filesize":6}}]"#
        for name in ["a/x", "y", "z", "ignore.bak", "new"] { _ = try source(name) }
        let plan = try await coordinator.analyze([UploadItem(path: root.path, bookmark: nil)])
        XCTAssertEqual(plan.rows.map(\.decision), [.duplicate, .excluded, .ready, .conflict, .conflict])
        XCTAssertEqual(plan.remaining, 1)
        let collision = try await coordinator.analyze([source("a/x"), source("b/x")])
        XCTAssertEqual(collision.rows.map(\.decision), [.conflict, .conflict])
        XCTAssertTrue(DraftTransport.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    func testPauseRestoreAndMultipart() async throws {
        let plan = try await coordinator.analyze([source("a"), source("b")])
        let paused = try await coordinator.transfer(plan, pause: {
            DraftTransport.requests.contains { $0.url?.lastPathComponent == "add" }
        }, log: { _ in }, progress: { _, _, _ in })
        XCTAssertEqual(paused.status, .paused)
        let restored = try XCTUnwrap(store.load().first)
        XCTAssertEqual(restored.remaining, 1)
        let saved = try Data(contentsOf: store.directory.appendingPathComponent(restored.id.uuidString + ".json"))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains(prefs.apiKey))
        let finished = try await runPlan(restored)
        XCTAssertEqual(finished.rows.map(\.decision), [.uploaded, .uploaded])
        XCTAssertEqual(try store.load().map(\.status), [.finished])
        let requests = DraftTransport.requests
        XCTAssertEqual(requests.map { $0.url!.lastPathComponent },
                       ["files","files","uploadurls","one","two","complete","add","files","uploadurls","one","two","complete","add"])
        for request in requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Dataverse-key"),
                           request.url?.host == "storage.invalid" ? nil : prefs.apiKey)
        }
        XCTAssertEqual(requests[3].value(forHTTPHeaderField: "Content-Length"), "3")
        XCTAssertEqual(requests[4].value(forHTTPHeaderField: "Content-Length"), "2")
        let tags = try JSONDecoder().decode([String:String].self, from: XCTUnwrap(requests[5].httpBody))
        XCTAssertEqual(tags, ["1":"one", "2":"two"])
        let registration = String(decoding: try XCTUnwrap(requests[6].httpBody), as: UTF8.self)
        XCTAssertTrue(registration.contains("jsonData"))
        XCTAssertTrue(registration.contains("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"))
    }

    func testMissingETagAbortsAndRetryOnlyFailures() async throws {
        let plan = try await coordinator.analyze([source("a")])
        DraftTransport.missingTag = true
        let result = try await runPlan(plan)
        XCTAssertEqual(result.status, .errors)
        XCTAssertEqual(result.rows.first?.decision, .failed)
        XCTAssertEqual(DraftTransport.requests.last?.httpMethod, "DELETE")
        XCTAssertFalse(DraftTransport.requests.contains { $0.url?.lastPathComponent == "add" })
        DraftTransport.missingTag = false
        DraftTransport.failOnce = true
        let retried = try await runPlan(result)
        XCTAssertEqual(retried.rows.first?.decision, .uploaded)
        XCTAssertEqual(DraftTransport.requests.filter { $0.url?.lastPathComponent == "abort" }.count, 2)
    }

    func testResumeRechecksRemoteAndSource() async throws {
        let plan = try await coordinator.analyze([source("a"), source("b")])
        try Data("changed".utf8).write(to: plan.rows[0].url)
        DraftTransport.files = #"[{"dataFile":{"filename":"b","filesize":5}}]"#
        let result = try await runPlan(plan)
        XCTAssertEqual(result.rows.map(\.decision), [.failed, .unverified])
        XCTAssertEqual(DraftTransport.requests.count, 2)
    }

    func testClassicFallbackAndSinglePUT() async throws {
        DraftTransport.classic = true
        let classic = try await coordinator.analyze([source("a")])
        let first = try await runPlan(classic)
        XCTAssertEqual(first.rows.first?.decision, .uploaded)
        let request = try XCTUnwrap(DraftTransport.requests.last)
        XCTAssertEqual(request.url?.lastPathComponent, "add")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("hello"))
        XCTAssertTrue(body.contains("jsonData"))
        DraftTransport.classic = false
        DraftTransport.single = true
        let single = try await coordinator.analyze([source("b")])
        let second = try await runPlan(single)
        XCTAssertEqual(second.rows.first?.decision, .uploaded)
        XCTAssertEqual(DraftTransport.requests.suffix(2).map { $0.url!.lastPathComponent }, ["one","add"])
    }

    func testCancelledSessionIsRecoverable() async throws {
        let plan = try await coordinator.analyze([source("a"), source("b")])
        let worker = coordinator
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await worker.transfer(plan, pause: { false }, log: { _ in }, progress: { _, _, _ in })
        }
        let stopped = try await task.value
        XCTAssertEqual(stopped.status, .cancelled)
        let saved = try XCTUnwrap(store.load().first)
        XCTAssertEqual(saved.remaining, 2)
        XCTAssertEqual(DraftTransport.requests.count, 1)
        let resumed = try await runPlan(saved)
        XCTAssertEqual(resumed.remaining, 0)
    }

    @MainActor
    func testReportAndConfigurationRenderAndRejectStalePlan() async throws {
        let item = try source("a")
        let plan = try await coordinator.analyze([item])
        let state = UploadState.shared
        let oldItems = state.items
        let oldPlan = state.plan
        let oldSection = state.section
        defer { state.items = oldItems; state.plan = oldPlan; state.section = oldSection }
        state.items = [item]
        state.plan = plan
        prefs.excludeRegex = ""
        XCTAssertTrue(state.matches(plan, settings: prefs))
        prefs.persistentId = "doi:changed"
        XCTAssertFalse(state.matches(plan, settings: prefs))
        for section in UploadState.Section.allCases {
            state.section = section
            let host = NSHostingView(rootView: DataverseUploadView(adapter: prefs))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 620)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
    }

    func testMixedResultResumesOnlyFailure() async throws {
        let plan = try await coordinator.analyze([source("a"), source("b")])
        let first = try await coordinator.transfer(plan, pause: { false }, log: { _ in }, progress: { done, _, _ in
            if done == 1 { DraftTransport.missingTag = true }
        })
        XCTAssertEqual(first.rows.map(\.decision), [.uploaded, .failed])
        DraftTransport.missingTag = false
        DraftTransport.requests = []
        let resumed = try await runPlan(first)
        XCTAssertEqual(resumed.rows.map(\.decision), [.uploaded, .uploaded])
        let calls = DraftTransport.requests.filter { $0.url?.lastPathComponent == "uploadurls" }
        XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(calls.first?.url?.query?.contains("filename=b") == true)
    }

    func testInvalidMultipartAndForeignControlURL() async throws {
        let source = try source("a")
        for endpoint in ["/complete", "https://foreign.invalid/complete"] {
            let info = DVDirectInitData(url: nil, urls: ["1":"https://storage.invalid/one"],
                                        partSize: endpoint == "/complete" ? 2 : 5, storageIdentifier: "x",
                                        abort: "/abort", complete: endpoint, headers: nil)
            do {
                try await coordinator.client.putParts(info, file: URL(fileURLWithPath: source.path),
                                                      size: 5, progress: { _ in })
                XCTFail("Invalid multipart response was accepted")
            } catch is DVError {}
        }
        XCTAssertEqual(DraftTransport.requests.map { $0.url!.lastPathComponent }, ["abort", "abort"])
    }

    func testLargeFileOffsetAndMultiChunkPart() throws {
        // Sparse prefix exercises offsets above 4 GiB without allocating that much space.
        let item = try source("large")
        let handle = try FileHandle(forUpdating: URL(fileURLWithPath: item.path))
        defer { try? handle.close() }
        let offset: UInt64 = (1 << 32) + 77
        try handle.seek(toOffset: offset)
        let bytes = Data(repeating: 0x7f, count: 2 * 1024 * 1024) + Data("tail".utf8)
        try handle.write(contentsOf: bytes)
        try handle.seek(toOffset: offset)
        let part = root.appendingPathComponent("part")
        try DataverseClient.copyPart(handle, length: Int64(bytes.count), to: part)
        XCTAssertEqual(try Data(contentsOf: part), bytes)
        XCTAssertEqual(try handle.offset(), offset + UInt64(bytes.count))
    }

    func testPartByteRanges() throws {
        let item = try source("a")
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: item.path))
        defer { try? handle.close() }
        for content in ["hel", "lo"] {
            let part = root.appendingPathComponent(content)
            try DataverseClient.copyPart(handle, length: Int64(content.count), to: part)
            XCTAssertEqual(try Data(contentsOf: part), Data(content.utf8))
        }
        XCTAssertThrowsError(try DataverseClient.copyPart(handle, length: 1, to: root.appendingPathComponent("short")))
    }
}
