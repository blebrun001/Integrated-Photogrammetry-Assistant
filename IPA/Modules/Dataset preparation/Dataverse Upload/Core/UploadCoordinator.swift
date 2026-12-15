import Foundation

/// Snapshot user preferences so edits elsewhere cannot redirect an active transfer.
struct UploadCoordinator {
    let client: DVClient
    let pid: String
    let pattern: String
    let verify: Bool
    let direct: Bool
    let retry: UploadRetryPolicy
    let interval: TimeInterval
    let every: Int
    let history: DVHistory

    init(client: DVClient, settings: any SettingsProviding, history: DVHistory = DVHistory()) {
        self.client = client
        pid = settings.persistentId
        pattern = settings.excludeRegex
        verify = settings.useChecksumForDuplicates
        direct = settings.useDirectUpload
        retry = UploadRetryPolicy(maxAttempts: settings.resumeOnFailure ? max(1, settings.maxRetryAttempts) : 1,
                                  baseBackoff: Double(settings.initialBackoffSeconds))
        interval = TimeInterval(settings.indexRefreshIntervalSeconds)
        every = settings.indexRefreshEveryNFiles
        self.history = history
    }

    private func draft() async throws -> DataverseDuplicateIndex {
        try Task.checkCancellation()
        return try await DataverseDuplicateIndex(files: client.listDraftFiles(persistentId: pid))
    }

    func analyze(_ items: [UploadItem]) async throws -> DVSession {
        if !pattern.isEmpty { _ = try NSRegularExpression(pattern: pattern) }
        let filter = RegexFilter(pattern: pattern)
        let index = try await draft()
        let roots = try SecurityScopedAccess.resolveURLs(for: items)
        defer { SecurityScopedAccess.stopAccess(to: roots) }
        var seen = Set<String>()
        var rows: [DVRow] = []
        for url in try FileSystem.scan(roots) where seen.insert(url.standardizedFileURL.path).inserted {
            try Task.checkCancellation()
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            guard let size = attributes.fileSize, let modified = attributes.contentModificationDate else {
                throw CocoaError(.fileReadUnknown)
            }
            let modelRoot = zip(roots, items).first { $0.0.standardizedFileURL == url.standardizedFileURL }?.1.modelRoot
            let bases = modelRoot.map { [URL(fileURLWithPath: $0, isDirectory: true)] } ?? roots
            let relative = FileSystem.relativePath(baseCandidates: bases, file: url).fullPath
            rows.append(DVRow(path: url.path, relative: relative, size: Int64(size), modified: modified,
                              decision: filter.accepts(url) ? .ready : .excluded))
        }
        let targets = Dictionary(grouping: rows.indices.filter { rows[$0].pending }) {
            rows[$0].relative.lowercased()
        }
        for group in targets.values {
            for i in group {
                try Task.checkCancellation()
                if group.count > 1 {
                    rows[i].decision = .conflict
                    rows[i].detail = NSLocalizedString("Multiple local sources target this path", comment: "Dataverse conflict")
                } else {
                    rows[i].decision = try index.classify(rows[i], verify: verify)
                    if rows[i].decision == .conflict {
                        rows[i].detail = NSLocalizedString("Remote path already used with different or ambiguous metadata", comment: "Dataverse conflict")
                    }
                }
            }
        }
        return DVSession(id: UUID(), server: client.server, pid: pid, sources: items, verify: verify, rows: rows)
    }

    func transfer(_ plan: DVSession, pause: @escaping @MainActor () -> Bool,
                  log: @escaping @MainActor (String) -> Void,
                  progress: @escaping @MainActor (Int, Int, String) -> Void) async throws -> DVSession {
        guard plan.server == client.server, plan.pid == pid else { throw DVError.serverError("Destination changed") }
        var session = plan
        let pending = plan.rows.indices.filter { plan.rows[$0].pending }
        let roots = try SecurityScopedAccess.resolveURLs(for: plan.sources)
        defer { SecurityScopedAccess.stopAccess(to: roots) }
        session.status = .interrupted
        session.updated = Date()
        try history.save(session)
        let refresh = DataverseIndexRefreshPolicy(interval: interval, everyFiles: every)
        do {
            var index = try await draft()
            for (position, i) in pending.enumerated() {
                try Task.checkCancellation()
                if await pause() {
                    session.status = .paused
                    break
                }
                let row = session.rows[i]
                await progress(position, pending.count, row.relative)
                session.rows[i].detail = ""
                for attempt in 0..<retry.maxAttempts {
                    try Task.checkCancellation()
                    if refresh.shouldRefresh(force: attempt > 0) {
                        index = try await draft()
                        refresh.recordRefresh()
                    }
                    do {
                        try row.validate()
                        let decision = try index.classify(row, verify: plan.verify)
                        if decision == .ready {
                            try await upload(row) { message in
                                Task { @MainActor in progress(position, pending.count, "\(row.relative) · \(message)") }
                            }
                            session.rows[i].decision = .uploaded
                        } else {
                            session.rows[i].decision = decision
                        }
                        break
                    } catch {
                        try Task.checkCancellation()
                        if retry.shouldRetry(error, attempt: attempt) {
                            await log(String(format: NSLocalizedString("Retry %lld · %@", comment: "Transfer retry"), Int64(attempt + 1), row.relative))
                            await retry.sleep(attempt: attempt + 1)
                            continue
                        }
                        session.rows[i].decision = .failed
                        if let urlError = error as? URLError {
                            session.rows[i].detail = String(format: NSLocalizedString("Network error (%lld)", comment: "Dataverse error"), Int64(urlError.errorCode))
                        } else {
                            session.rows[i].detail = error.localizedDescription
                        }
                        break
                    }
                }
                let result = session.rows[i]
                await log("\(result.decision.localized) · \(result.relative) \(result.detail)")
                await progress(position + 1, pending.count, row.relative)
                refresh.recordProcessedFile()
                // Limit full-manifest rewrites. The fresh draft reconciles any missing checkpoint.
                if Date().timeIntervalSince(session.updated) >= 3 {
                    session.updated = Date()
                    try history.save(session)
                }
            }
            if session.status != .paused {
                session.status = session.remaining == 0 ? .finished : .errors
            }
        } catch {
            session.status = Task.isCancelled ? .cancelled : .interrupted
            session.updated = Date()
            try history.save(session)
            if !Task.isCancelled { throw error }
            return session
        }
        session.updated = Date()
        try history.save(session)
        return session
    }

    private func upload(_ row: DVRow, progress: @escaping (String) -> Void) async throws {
        let mime = MimeType.infer(url: row.url)
        if direct {
            let info: DVDirectInitData
            do {
                info = try await client.requestDirectUploadInit(persistentId: pid, fileSize: row.size,
                                                                fileName: row.url.lastPathComponent, mime: mime).data
            } catch DVError.badStatusCode(let code) where code == 400 || code == 404 {
                return try await classic(row, progress: progress)
            }
            if let raw = info.url, let url = URL(string: raw), url.host != nil,
               url.scheme == "https" || url.scheme == "http" {
                try await client.putFileToS3(preSignedURL: url, headers: info.headers, fileURL: row.url)
            } else if info.urls != nil {
                try await client.putParts(info, file: row.url, size: row.size, progress: progress)
            } else {
                throw DVError.initDidNotReturnURL
            }
            progress("SHA-256")
            let hash = try FileHasher.sha256(of: row.url)
            try row.validate()
            let payload = DVFinalizeRequest(storageIdentifier: info.storageIdentifier,
                                            fileName: row.url.lastPathComponent, mimeType: mime,
                                            directoryLabel: row.directory, sha256: hash)
            try await client.finalizeDirectUpload(persistentId: pid, payload: payload)
        } else {
            try await classic(row, progress: progress)
        }
    }

    private func classic(_ row: DVRow, progress: @escaping (String) -> Void) async throws {
        try Task.checkCancellation()
        try await client.uploadMultipart(persistentId: pid, fileURL: row.url, directoryLabel: row.directory,
                                         log: progress, progress: progress, shouldCancel: { Task.isCancelled })
    }
}
