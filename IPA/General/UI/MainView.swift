import SwiftUI

extension Notification.Name {
    static let openDataverseUpload = Notification.Name("IPA.OpenDataverseUpload")
    static let openModel = Notification.Name("IPA.OpenModel")
    static let autoScaledModel = Notification.Name("IPA.AutoScaledModel")
}

struct MainView: View {
    enum Step: String, CaseIterable {
        case photos = "Photos", capture = "Reconstruction"
        case viewer = "3D Model", export = "Export", tools = "Tools"

        var shortcut: KeyEquivalent {
            switch self {
            case .photos: "1"
            case .capture: "2"
            case .viewer: "3"
            case .export: "5"
            case .tools: "6"
            }
        }

        var symbol: String {
            switch self {
            case .photos: "photo.stack"
            case .capture: "cube.transparent"
            case .viewer: "cube"
            case .export: "square.and.arrow.up"
            case .tools: "wrench.and.screwdriver"
            }
        }
    }
    enum Tool: String, CaseIterable {
        case markers = "Print QR markers", rename = "OBJ Renamer", structure = "Folder Structure", bone = "Bone Folder", readme = "README Generator", upload = "Dataverse Upload"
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
        var showingQR = false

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

    private func chooseModel() {
        viewer.chooseModel()
        if viewer.pending != nil {
            navigation.showingQR = false
            step = .viewer
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Step.allCases, id: \.self) { item in
                    let requirement = prerequisite(for: item)
                    if item == .tools { Divider().frame(height: 20).padding(.horizontal, 4) }
                    Button {
                        if item == .viewer && step == .viewer { navigation.showingQR = false }
                        step = item
                    } label: {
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
        .onReceive(NotificationCenter.default.publisher(for: .openDataverseUpload)) { _ in
            if !UploadState.shared.busy { UploadState.shared.section = .configuration }
            navigation.openTool(.upload)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openModel)) { note in open(note, automatic: false) }
        .onReceive(NotificationCenter.default.publisher(for: .autoScaledModel)) { note in open(note, automatic: true) }
        .onChange(of: viewer.sourceRevision) {
            navigation.showingQR = false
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
                PhotoReview(session: photos, chooseModel: chooseModel,
                            markers: { navigation.openTool(.markers) })
            case .capture:
                PhotogrammetryTabView(viewModel: capture, protectedModels: [viewer.source, viewer.pending].compactMap { $0 }, review: { step = .photos }).environmentObject(photos)
            case .viewer:
                if navigation.showingQR && scale.objURL != nil {
                    AutoScaleTabView(back: { navigation.showingQR = false }, manual: {
                        navigation.showingQR = false
                        viewer.control("tool", value: "Calibrate")
                    }, markers: { navigation.openTool(.markers) })
                } else {
                    ViewerTabView(model: viewer) { navigation.showingQR = true }
                }
            case .export:
                ExportWorkspace(viewer: viewer, chooseModel: chooseModel) {
                    UploadState.shared.section = .configuration
                    navigation.openTool(.upload)
                }
            case .tools:
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Tool.allCases, id: \.self) { entry in
                            if entry == .markers { toolHeading("Before capture") }
                            if entry == .rename { toolHeading("File preparation") }
                            if entry == .bone { toolHeading("Zoo") }
                            if entry == .readme { toolHeading("Publication") }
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
                        case .upload: DataverseUploadTabView(sourceFiles: viewer.sourceFiles,
                            export: viewer.lastExport, outdated: viewer.exportOutdated, readme: readme.generatedFile)
                        case .markers: MarkerSheetView()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    private func toolHeading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.top, 8)
    }

    private func prerequisite(for step: Step) -> LocalizedStringKey? {
        switch step {
        case .capture where !capture.isProcessing && !photos.photos.contains(where: \.selected):
            "Select photos for reconstruction."
        default: nil
        }
    }

    private func open(_ note: Notification, automatic: Bool) {
        if let url = note.object as? URL {
            navigation.showingQR = false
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

private struct ExportWorkspace: View {
    @ObservedObject var viewer: ViewerViewModel
    let chooseModel: () -> Void
    let prepareUpload: () -> Void
    @ObservedObject private var upload = UploadState.shared

    private var formatDescription: LocalizedStringKey {
        switch viewer.exportFormat {
        case "obj": "OBJ: mesh with materials and available textures."
        case "glb": "GLB · Binary glTF with embedded materials and textures."
        case "gltf": "glTF: model and materials for 3D applications and the web."
        case "ply": "PLY: mesh without image textures or material assignments."
        case "stl": "STL: geometry only, useful for 3D printing."
        case "usdz": "USDZ: model and materials for Apple applications."
        case "3mf": "3MF: mesh with colors and diffuse textures for 3D printing."
        default: ""
        }
    }

    var body: some View {
        Form {
            Section("Model to export") {
                if let source = viewer.source {
                    LabeledContent("Model", value: source.lastPathComponent)
                        .textSelection(.enabled)
                } else {
                    Button("Open model…", systemImage: "folder", action: chooseModel)
                        .accessibilityIdentifier("export.open")
                }
                if viewer.temporary && viewer.needsSaving {
                    Label("Temporary · Export to keep", systemImage: "clock").foregroundStyle(.orange)
                    } else if viewer.needsSaving || viewer.hasReferences {
                        Label("Unsaved changes", systemImage: "pencil").foregroundStyle(.orange)
                }
                if viewer.source != nil && !viewer.calibrated {
                    Label("Scale unverified. Check the units before using this file for measurements.",
                          systemImage: "ruler").foregroundStyle(.secondary)
                }
            }
            if viewer.source != nil {
                Section("Export options") {
                    Picker("File format", selection: $viewer.exportFormat) {
                        ForEach(ViewerViewModel.formats, id: \.self) { item in
                            Text(item.uppercased()).tag(item)
                        }
                    }.accessibilityIdentifier("export.format")
                    Text(formatDescription).foregroundStyle(.secondary)
                    Button("Export", systemImage: "square.and.arrow.up") {
                        viewer.export(format: viewer.exportFormat)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!viewer.canExport || viewer.exporting)
                    .accessibilityIdentifier("viewer.export")
                    if viewer.exporting { ProgressView().controlSize(.small) }
                    if !viewer.exportStatus.isEmpty {
                        Text(viewer.exportStatus).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if let result = viewer.lastExport {
                Section("Last export") {
                    Text(result.file.lastPathComponent).font(.headline).textSelection(.enabled)
                    Text(result.file.deletingLastPathComponent().path).foregroundStyle(.secondary).textSelection(.enabled)
                    if viewer.exportOutdated {
                        Label("Model edited since export", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    HStack {
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting(result.files)
                        }
                        Button("Prepare Dataverse upload", systemImage: "icloud.and.arrow.up", action: prepareUpload)
                            .disabled(upload.busy)
                            .accessibilityIdentifier("export.dataverse")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
