import SwiftUI

@MainActor
final class UploadState: ObservableObject {
    static let shared = UploadState()
    enum Section: String, CaseIterable {
        case configuration = "Configuration", analysis = "Analysis", transfer = "Transfer", history = "History"
    }

    @Published var section = Section.configuration
    @Published var items: [UploadItem] = []
    @Published var plan: DVSession?
    @Published var sessions: [DVSession] = []
    @Published var message = ""
    @Published var log: [String] = []
    @Published var current = ""
    @Published var done = 0
    @Published var total = 0
    @Published var pausing = false
    @Published var task: Task<Void, Never>?
    private var operation = UUID()
    private var analysisPattern = ""
    var busy: Bool { task != nil }

    func reload() async {
        do {
            sessions = try await Task.detached { try DVHistory().load() }.value
        } catch { message = error.localizedDescription }
    }

    func matches(_ session: DVSession, settings: any SettingsProviding) -> Bool {
        guard session.server.absoluteString == settings.server, session.pid == settings.persistentId,
              !settings.apiKey.isEmpty else { return false }
        return session.status != .analyzed || (session.sources == items && session.sources.map(\.modelRoot) == items.map(\.modelRoot) && session.verify == settings.useChecksumForDuplicates
            && analysisPattern == settings.excludeRegex)
    }

    func start(_ settings: any SettingsProviding, client: DVClient.Type, session: DVSession? = nil) {
        guard !busy else { return }
        guard let server = URL(string: settings.server), ["https", "http"].contains(server.scheme),
              server.host != nil, server.user == nil, server.password == nil,
              server.query == nil, server.fragment == nil else {
            message = DVError.invalidServerURL.localizedDescription
            return
        }
        if let session, !matches(session, settings: settings) { return }
        let coordinator = UploadCoordinator(client: client.init(server: server, apiKey: settings.apiKey), settings: settings)
        let sources = items
        let token = UUID()
        operation = token
        section = session == nil ? .analysis : .transfer
        plan = session
        message = ""
        current = ""
        done = 0
        total = session?.remaining ?? 0
        log = []
        pausing = false
        analysisPattern = settings.excludeRegex
        task = Task {
            defer { task = nil; pausing = false; current = "" }
            do {
                if let session {
                    let result = try await coordinator.transfer(session, pause: { self.pausing }, log: {
                        self.log.append($0)
                    }, progress: { completed, count, label in
                        guard self.operation == token, self.busy, completed >= self.done else { return }
                        self.done = completed
                        self.total = count
                        self.current = label
                    })
                    plan = result
                    log.append(result.status.localized + " · " + result.summary)
                } else {
                    let result = try await coordinator.analyze(sources)
                    try Task.checkCancellation()
                    plan = result
                }
            } catch {
                message = Task.isCancelled ? NSLocalizedString("Cancelled", comment: "Transfer cancelled") : error.localizedDescription
                if session != nil { plan = nil }
            }
            if session != nil { await reload() }
        }
    }
}
