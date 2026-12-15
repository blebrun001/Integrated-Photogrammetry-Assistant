//  DataverseUploadTabView.swift
//  Wrapper view that hosts the Dataverse uploader inside IPA's module layout.

import SwiftUI

struct DataverseUploadTabView: View {
    @StateObject private var adapter: IPASettingsAdapter

    let sourceFiles: [URL]
    private let export: ViewerViewModel.ModelExport?
    private let outdated: Bool
    private let readme: URL?

    init(sourceFiles: [URL] = [],
         export: ViewerViewModel.ModelExport? = nil, outdated: Bool = false, readme: URL? = nil, settingsManager: SettingsManager = SettingsManager.instance) {
        self.sourceFiles = sourceFiles
        self.export = export
        self.outdated = outdated
        self.readme = readme
        _adapter = StateObject(wrappedValue: IPASettingsAdapter(settingsManager: settingsManager))
    }

    var body: some View {
        DataverseUploadView(adapter: adapter, client: DataverseClient.self, sourceFiles: sourceFiles,
                            export: export, outdated: outdated, readme: readme)
            .padding(.bottom, 8)
            .background(Color(nsColor: .windowBackgroundColor))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
