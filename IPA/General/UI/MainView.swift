import SwiftUI

extension Notification.Name {
    static let openDataverseUpload = Notification.Name("IPA.OpenDataverseUpload")
    static let openModel = Notification.Name("IPA.OpenModel")
    static let autoScaledModel = Notification.Name("IPA.AutoScaledModel")
}

struct MainView: View {
    enum Step: String, CaseIterable {
        case photos = "Photos", capture = "Reconstruction"
        case viewer = "Viewer", scale = "Auto Scale", tools = "Tools"

        var shortcut: KeyEquivalent {
            switch self {
            case .photos: "1"
            case .capture: "2"
            case .viewer: "3"
            case .scale: "4"
            case .tools: "5"
            }
        }

        var symbol: String {
            switch self {
            case .photos: "photo.stack"
            case .capture: "cube.transparent"
            case .viewer: "view.3d"
            case .scale: "qrcode.viewfinder"
            case .tools: "wrench.and.screwdriver"
            }
        }
    }
    enum Tool: String, CaseIterable {
        case rename = "OBJ Renamer", structure = "Folder Structure", bone = "Bone Folder", readme = "README Generator", upload = "Dataverse Upload", markers = "Print QR markers"
        var symbol: String {
            switch self {
            case .rename: "pencil.line"
            case .structure: "folder.badge.gearshape"
            case .bone: "folder.badge.plus"
            case .readme: "doc.text"
            case .upload: "icloud.and.arrow.up"
            case .markers: "qrcode"
            }
        }
    }
    @Observable final class Navigation {
        var step = Step.photos
        var tool = Tool.rename
        var showViewer = true

        func openTool(_ entry: Tool) {
            tool = entry
            step = .tools
        }
    }
    @State var navigation = Navigation()
    private var step: Step {
        get { navigation.step }
        nonmutating set { navigation.step = newValue }
    }
    private var tool: Tool { navigation.tool }
    @StateObject private var photos = PhotoSession()
    @StateObject private var viewer = ViewerViewModel()
    @EnvironmentObject var capture: PhotogrammetryViewModel
    @EnvironmentObject var scale: AutoScaleViewModel
    @EnvironmentObject var renamer: OBJRenamerViewModel
    @EnvironmentObject var readme: ReadmeGeneratorViewModel
    @EnvironmentObject var folders: FolderStructureViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(ViewerViewModel.formats, id: \.self) { format in
                        Button(format.uppercased()) { viewer.export(format: format) }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(!viewer.canExport)
                .accessibilityIdentifier("viewer.export")
                Divider().frame(height: 20).padding(.horizontal, 6)
                ForEach(Step.allCases, id: \.self) { item in
                    let requirement = prerequisite(for: item)
                    Button { step = item } label: {
                        HStack(spacing: 5) {
                            Label(LocalizedStringKey(item.rawValue), systemImage: item.symbol)
                                .lineLimit(1)
                                .fixedSize()
                            if item == .capture && capture.isProcessing {
                                Text(capture.progress, format: .percent.precision(.fractionLength(0)))
                                    .font(.caption.monospacedDigit()).foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .buttonStyle(WorkspaceTabStyle(selected: item == step))
                    .keyboardShortcut(item.shortcut, modifiers: .command)
                    .accessibilityIdentifier("step.\(String(describing: item))")
                    .accessibilityAddTraits(item == step ? .isSelected : [])
                    .disabled(requirement != nil)
                    .help(requirement ?? LocalizedStringKey(item.rawValue))
                }
                Spacer(minLength: 6)
                Divider().frame(height: 20)
                LanguageMenuButton().fixedSize().padding(.leading, 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            workspace
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 920, minHeight: 650)
        .inspector(isPresented: Binding(
            get: { navigation.showViewer && step != .viewer },
            set: { if step != .viewer { navigation.showViewer = $0 } }
        )) {
            ViewerTabView(model: viewer)
                .inspectorColumnWidth(min: 450, ideal: 680, max: 1000)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { navigation.showViewer.toggle() } label: {
                    Label("Viewer", systemImage: "sidebar.right")
                }
                .accessibilityIdentifier("viewer.toggle")
                .disabled(step == .viewer)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDataverseUpload)) { _ in navigation.openTool(.upload) }
        .onReceive(NotificationCenter.default.publisher(for: .openModel)) { note in open(note, automatic: false) }
        .onReceive(NotificationCenter.default.publisher(for: .autoScaledModel)) { note in open(note, automatic: true) }
        .onChange(of: viewer.sourceRevision) {
            guard let url = viewer.source else { scale.objURL = nil; return }
            if url.pathExtension.lowercased() == "obj" { scale.setOBJ(url: url) }
            else { scale.objURL = nil }
            let folder = url.deletingLastPathComponent()
            renamer.folder = folder
            readme.folder = folder
            folders.baseDir = folder
        }
        .onChange(of: photos.photos.first?.id) {
            if let folder = photos.photos.first?.id.deletingLastPathComponent() {
                capture.mainFolder = folder
                if folders.baseDir == nil { folders.baseDir = folder }
                if readme.folder == nil { readme.folder = folder }
            }
        }
    }

    @ViewBuilder
    private var workspace: some View {
            switch step {
            case .photos:
                PhotoReview(session: photos)
            case .capture:
                PhotogrammetryTabView(viewModel: capture).environmentObject(photos)
            case .viewer: ViewerTabView(model: viewer)
            case .scale: AutoScaleTabView()
            case .tools:
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Tool.allCases, id: \.self) { entry in
                            Button { navigation.openTool(entry) } label: {
                                Label(LocalizedStringKey(entry.rawValue), systemImage: entry.symbol)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .contentShape(Rectangle())
                                    .background(tool == entry ? Color.accentColor.opacity(0.16) : .clear,
                                                in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("tool.\(String(describing: entry))")
                            .accessibilityAddTraits(tool == entry ? .isSelected : [])
                        }
                        Spacer()
                    }
                    .padding(12)
                    .frame(width: 206)
                    .background(.bar)
                    Divider()
                    Group {
                        switch tool {
                        case .rename: OBJRenameTabView()
                        case .structure: FolderStructureTabView()
                        case .bone: BoneFolderTabView()
                        case .readme: ReadmeGeneratorTabView()
                        case .upload: DataverseUploadTabView(suggestedFile: viewer.source)
                        case .markers: MarkerSheetView()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    private func prerequisite(for step: Step) -> LocalizedStringKey? {
        switch step {
        case .capture where !capture.isProcessing && !photos.photos.contains(where: \.selected):
            "Select photos for reconstruction."
        case .scale where scale.objURL == nil && viewer.source?.pathExtension.lowercased() != "obj":
            "Open an OBJ model to use automatic scaling."
        default: nil
        }
    }

    private func open(_ note: Notification, automatic: Bool) {
        if let url = note.object as? URL {
            viewer.open(url, automatic: automatic)
            step = .viewer
        }
    }
}

private struct WorkspaceTabStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 9)
            .frame(height: 34)
            .foregroundStyle(enabled ? Color.primary : Color(nsColor: .disabledControlTextColor))
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? Color.accentColor.opacity(0.15)
                          : Color.primary.opacity(enabled && (hovering || configuration.isPressed) ? 0.08 : 0))
            }
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule().fill(Color.accentColor).frame(width: 20, height: 3)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
