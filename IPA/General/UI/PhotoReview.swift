import SwiftUI
import QuickLook

struct PhotoReview: View {
    @ObservedObject var session: PhotoSession
    let chooseModel: () -> Void
    let configure: () -> Void
    let markers: () -> Void
    @State private var preview: URL?
    @State private var confirmClear = false
    @State private var dropTargeted = false

    private enum Filter: String, CaseIterable {
        case all = "All photos", flagged = "Flagged", excluded = "Excluded"
    }
    @State private var filter = Filter.all
    private var visible: [Int] {
        session.photos.indices.filter { index in
            switch filter {
            case .all: true
            case .flagged: !session.photos[index].defects.isEmpty
            case .excluded: !session.photos[index].selected
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Source photos")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("\(session.selected.count) / \(session.photos.count) selected")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                if session.imports > 0 { ProgressView().controlSize(.small) }
                if !session.photos.isEmpty {
                    Button("Add photos…", systemImage: "plus", action: choosePhotos)
                }
            }
            if !session.photos.isEmpty { qualityControls }
            if session.photos.isEmpty {
                WorkspacePlaceholder(
                    symbol: "photo.stack",
                    title: "Drop photos or a folder here",
                    detail: Text("Original files stay in their current location."),
                    dropTargeted: dropTargeted
                ) {
                    HStack {
                        Button("Add photos…", systemImage: "plus", action: choosePhotos)
                            .buttonStyle(.borderedProminent)
                        Button("Open model…", systemImage: "view.3d", action: chooseModel)
                            .accessibilityIdentifier("photos.openModel")
                    }
                    Text("For QR calibration, include a printed marker in the photos.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Print QR markers", action: markers).buttonStyle(.link)
                }
            } else {
                let indices = visible
                HStack {
                    Picker("Source photos", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { entry in
                            Text(LocalizedStringKey(entry.rawValue)).tag(entry)
                        }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Text(indices.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Undo selection", systemImage: "arrow.uturn.backward") { session.undoSelection() }
                        .labelStyle(.iconOnly)
                        .help("Undo selection")
                        .disabled(!session.canUndoSelection)
                    Menu("Selection") {
                        Button("Select visible") { session.select(indices, enabled: true) }.disabled(indices.isEmpty)
                        Button("Deselect visible") { session.select(indices, enabled: false) }.disabled(indices.isEmpty)
                        Button("Use automatic selection") { session.select(indices, enabled: nil) }
                            .disabled(indices.isEmpty)
                        Divider()
                        Button("Clear photo list…", role: .destructive) { confirmClear = true }
                    }.fixedSize()
                }
                if session.isAnalyzing { ProgressView(value: session.progress) }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                        ForEach(indices, id: \.self) { index in
                            let item = session.photos[index]
                            PhotoTile(photo: item) { session.select([index], enabled: $0) }
                                .disabled(item.unreadable)
                                .overlay(alignment: .topTrailing) {
                                    Button("Inspect original", systemImage: "magnifyingglass") { preview = item.id }
                                        .labelStyle(.iconOnly)
                                        .help("Inspect original")
                                        .padding(6)
                                }
                        }
                    }.padding(3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if indices.isEmpty { Text("No matching photos").foregroundStyle(.secondary) }
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .allowsHitTesting(false)
                    }
                }
            }
            if !session.photos.isEmpty || !session.status.isEmpty {
                Divider()
                HStack {
                    let count = session.selected.count
                    VStack(alignment: .leading, spacing: 3) {
                        if !session.status.isEmpty { Text(session.status).font(.callout).foregroundStyle(.secondary) }
                        if count < 2 { Text("Select multiple views of the same subject.") }
                    }
                    Spacer()
                    if count >= 2 {
                        Label(count.formatted(), systemImage: "photo.stack")
                        Button("Configure reconstruction", systemImage: "chevron.right", action: configure)
                            .buttonStyle(.borderedProminent)
                            .disabled(session.isAnalyzing || session.imports > 0)
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .quickLookPreview($preview, in: visible.map { session.photos[$0].id })
        .alert("Remove all photos from this session?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear photos", role: .destructive) {
                preview = nil
                filter = .all
                session.clear()
            }
        } message: {
            Text("This clears the photo selection for this session. Original files and saved models stay on disk.")
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await session.add(urls) }
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private var qualityControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Photo quality", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Toggle("Deselect flagged photos", isOn: $session.exclude)
                    .onChange(of: session.exclude) { session.applyExclusion() }
                Button("Analyze again", systemImage: "arrow.clockwise") { session.analyze() }
            }
            HStack(spacing: 24) {
                tolerance("Blur", $session.blur)
                tolerance("Highlights", $session.highlights)
                tolerance("Shadows", $session.shadows)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func tolerance(_ label: String, _ value: Binding<Double>) -> some View {
        let name = NSLocalizedString(label, comment: "Photo quality")
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(name) tolerance · \(Int(value.wrappedValue * 100))%")
                .font(.callout).monospacedDigit()
            Slider(value: value, in: 0...1) { Text(name) }
                .labelsHidden()
                .onChange(of: value.wrappedValue) { session.applyExclusion() }
        }
    }

    private func choosePhotos() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            let urls = panel.urls
            Task { await session.add(urls) }
        }
    }
}

private struct PhotoTile: View {
    let photo: PhotoItem
    let select: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { photo.selected }, set: select)) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Rectangle().fill(.quaternary)
                    if let thumb = photo.preview {
                        Image(nsImage: thumb).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo").font(.title).foregroundStyle(.secondary)
                    }
                }
                .frame(height: 104)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: photo.selected ? "checkmark.square.fill" : "square")
                            .foregroundStyle(photo.selected ? Color.accentColor : .secondary)
                        Text(photo.id.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if !photo.defects.isEmpty {
                        Label(photo.defects.map { NSLocalizedString($0, comment: "Photo quality") }
                            .joined(separator: " · "), systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(9)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(photo.selected ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor))
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("photo.\(photo.id.lastPathComponent)")
        .help(photo.id.path)
    }
}
