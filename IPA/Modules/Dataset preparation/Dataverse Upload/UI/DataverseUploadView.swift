import SwiftUI

struct DataverseUploadView<Settings: SettingsProviding>: View {
    @ObservedObject private var state = UploadState.shared
    @ObservedObject private var settings: Settings
    private let sourceFiles: [URL]
    private let export: ViewerViewModel.ModelExport?
    private let outdated: Bool
    private let readme: URL?
    private let clientType: DVClient.Type
    private let formLabelWidth: CGFloat = 160
    private var excludeRegex: String { settings.excludeRegex }
    @State private var confirmCancel = false

    init(adapter: Settings, client: DVClient.Type = DataverseClient.self, sourceFiles: [URL] = [],
         export: ViewerViewModel.ModelExport? = nil, outdated: Bool = false, readme: URL? = nil) {
        self.sourceFiles = sourceFiles
        self.export = export
        self.outdated = outdated
        self.readme = readme
        self.settings = adapter
        self.clientType = client
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Section", selection: $state.section) {
                ForEach(UploadState.Section.allCases, id: \.self) { tab in
                    Text(LocalizedStringKey(tab.rawValue)).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if !state.message.isEmpty {
                Text(state.message).foregroundStyle(.red).textSelection(.enabled)
            }
            if state.busy { controls }
            Divider()
            switch state.section {
            case .configuration:
                ScrollView {
                    VStack(spacing: 16) {
                        connectionGroup
                        selectionSummaryGroup
                        uploadOptionsGroup
                    }.padding(.vertical, 6)
                }.disabled(state.busy)
                Button("Analyze draft") { state.start(settings, client: clientType) }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.busy || state.items.isEmpty || settings.server.isEmpty ||
                              settings.apiKey.isEmpty || settings.persistentId.isEmpty)
            case .analysis:
                if let session = state.plan, !state.busy {
                    DVReport(session: session)
                    action(session)
                } else {
                    ContentUnavailableView(state.busy ? "Working…" : "Analyze a selection in Configuration",
                                           systemImage: "doc.text.magnifyingglass")
                }
            case .transfer:
                if let session = state.plan, session.status != .analyzed || state.busy {
                    HStack {
                        Text(session.pid).font(.headline)
                        Spacer()
                        Button("Copy Log") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(state.log.joined(separator: "\n"), forType: .string)
                        }
                    }
                    LogView(entries: state.log, retryMessage: "", cancelMessage: "")
                    if !state.busy {
                        Text(session.status.localized).font(.headline)
                        Text(session.summary)
                        action(session)
                    }
                } else {
                    ContentUnavailableView("No active transfer", systemImage: "arrow.up.circle")
                }
            case .history:
                history
            }
        }
        .padding(20)
        .frame(minWidth: 700, minHeight: 500)
        .task { await state.reload() }
        .confirmationDialog("Cancel this transfer?", isPresented: $confirmCancel) {
            Button("Cancel transfer", role: .destructive) { state.task?.cancel() }
        } message: { Text("Completed files stay in the draft. Resume remaining files from History.") }
    }

    private var controls: some View {
        HStack {
            if state.total == 0 {
                ProgressView().controlSize(.small)
                Text("Analyzing draft…")
                Spacer()
                Button("Cancel") { state.task?.cancel() }
            } else {
                VStack(alignment: .leading) {
                    ProgressView(value: Double(state.done), total: Double(state.total))
                    Text("\(state.done) / \(state.total) · \(state.current)").lineLimit(1).truncationMode(.middle)
                }
                Button(state.pausing ? "Pausing after this file…" : "Pause") { state.pausing = true }
                    .disabled(state.pausing)
                Button("Cancel") { confirmCancel = true }
            }
        }
    }

    @ViewBuilder
    private func action(_ session: DVSession) -> some View {
        if session.remaining > 0 {
            if state.matches(session, settings: settings) {
                Button(session.status == .analyzed ? "Upload \(session.remaining) files" : "Resume \(session.remaining) files") {
                    state.start(settings, client: clientType, session: session)
                }.buttonStyle(.borderedProminent).disabled(state.busy)
            } else {
                Text(session.status == .analyzed ? "Configuration changed. Analyze again." :
                        "Set the same server and dataset and enter your API key to resume.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var history: some View {
        List(state.sessions) { session in
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(session.pid).font(.headline)
                    Text(session.server.absoluteString).foregroundStyle(.secondary)
                    Text(session.summary)
                    Text("\(session.updated.formatted()) · \(session.status.localized)").font(.caption)
                }
                Spacer()
                Button("Report") {
                    state.log = session.rows.map { "\($0.decision.localized) · \($0.relative) \($0.detail)" }
                    state.plan = session
                    state.message = ""
                    state.section = .analysis
                }.disabled(state.busy).buttonStyle(.bordered)
            }.padding(.vertical, 6)
        }.overlay {
            if state.sessions.isEmpty {
                ContentUnavailableView("No transfers yet", systemImage: "clock")
            }
        }
    }

    private var connectionGroup: some View {
        GroupBox("Dataverse Connection") {
            SectionCaption(text: NSLocalizedString("Link the uploader to the correct Dataverse instance and dataset draft.", comment: "Connection help text"))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Server")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    TextField("https://…", text: $settings.server)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("API Key")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    SecureField("API key", text: $settings.apiKey)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("DOI / persistentId")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    TextField("doi:…", text: $settings.persistentId)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var uploadOptionsGroup: some View {
        GroupBox("Upload Options") {
            SectionCaption(text: NSLocalizedString("Control filtering, retries, and cache refreshes before the app talks to Dataverse.", comment: "Upload options help text"))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Exclude regex")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    TextField(#"^\..*"#, text: $settings.excludeRegex)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Direct upload")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    Toggle("", isOn: $settings.useDirectUpload)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Automatic retries")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    Toggle("", isOn: $settings.resumeOnFailure)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Index (time)")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    Stepper(value: $settings.indexRefreshIntervalSeconds, in: 5...600, step: 5) {
                        Text("\(settings.indexRefreshIntervalSeconds) s")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Index (files)")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    Stepper(value: $settings.indexRefreshEveryNFiles, in: 1...500, step: 1) {
                        Text("\(settings.indexRefreshEveryNFiles)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Verify checksums")
                        .foregroundStyle(.secondary)
                        .frame(width: formLabelWidth, alignment: .trailing)
                    Toggle("", isOn: $settings.useChecksumForDuplicates)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func suggestion(_ title: LocalizedStringKey, files: [URL], stale: Bool) -> some View {
        let missing = files.filter { url in
            !state.items.contains { item in
                item == UploadItem(path: url.path, bookmark: nil) &&
                (files.count == 1 || item.modelRoot == files.first?.deletingLastPathComponent().path)
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Add to selection") {
                    for url in missing {
                        let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                        let item = UploadItem(path: url.path, bookmark: bookmark,
                                              modelRoot: files.count > 1 ? files.first?.deletingLastPathComponent().path : nil)
                        state.items.removeAll { $0 == item }
                        state.items.append(item)
                    }
                }.disabled(missing.isEmpty)
            }
            if stale {
                Label("Model edited since export", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(files, id: \.self) { file in
                Label(file.lastPathComponent, systemImage: missing.contains(file) ? "doc" : "checkmark.circle")
                    .help(file.path).textSelection(.enabled)
            }
        }
    }

    private var selectionSummaryGroup: some View {
        GroupBox("Selection & Summary") {
            SectionCaption(text: NSLocalizedString("Select files and folders to compare with the draft.", comment: "Selection help text"))
            VStack(alignment: .leading, spacing: 16) {
                if let export {
                    suggestion("Last export", files: export.files, stale: outdated)
                }
                if let source = sourceFiles.first, source.standardizedFileURL != export?.file.standardizedFileURL {
                    suggestion("Source model", files: sourceFiles, stale: false)
                }
                if let readme {
                    suggestion("README", files: [readme], stale: false)
                }
                FileListView(items: $state.items)
                Divider()
                CommandPreviewView(server: settings.server,
                                   persistentId: settings.persistentId,
                                   excludeRegex: excludeRegex,
                                   count: state.items.count)
            }
        }
    }

    private struct SectionCaption: View {
        let text: String

        var body: some View {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
        }
    }

    /// Launch the upload workflow and bridge progress back to the UI.
}

private struct DVReport: View {
    let session: DVSession
    @State private var filter: DVDecision?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(session.pid).font(.headline)
                Spacer()
                Text("\(session.rows.count) files")
                Text(session.rows.reduce(Int64(0)) { $0 + $1.size }, format: .byteCount(style: .file))
            }
            Text(session.server.absoluteString).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack {
                    Button("All (\(session.rows.count))") { filter = nil }
                    ForEach(DVDecision.allCases, id: \.self) { kind in
                        let rows = session.rows.filter { $0.decision == kind }
                        if !rows.isEmpty {
                            Button {
                                filter = kind
                            } label: {
                                VStack {
                                    Text("\(kind.localized) · \(rows.count)")
                                    Text(rows.reduce(Int64(0)) { $0 + $1.size }, format: .byteCount(style: .file))
                                        .font(.caption)
                                }.padding(4)
                            }.tint(filter == kind ? Color.accentColor : Color.secondary)
                        }
                    }
                }.buttonStyle(.bordered)
            }
            Text("Conflicts and unverified matches are skipped. Resume retries only failed and pending files.")
                .font(.callout).foregroundStyle(.secondary)
            List(session.rows.filter { filter == nil || $0.decision == filter }) { row in
                HStack {
                    VStack(alignment: .leading) {
                        Text(row.relative).lineLimit(1).truncationMode(.middle).help(row.path)
                        if row.decision == .conflict {
                            Text(row.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        if !row.detail.isEmpty { Text(row.detail).font(.caption) }
                    }
                    Spacer()
                    Text(row.size, format: .byteCount(style: .file)).foregroundStyle(.secondary)
                    Text(row.decision.localized)
                        .foregroundStyle(row.decision == .conflict || row.decision == .failed ? Color.orange : Color.primary)
                        .frame(width: 145, alignment: .trailing)
                }
            }
        }.onChange(of: session.id) { filter = nil }
    }
}
