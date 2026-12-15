import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct ViewerTabView: View {
    @ObservedObject var model: ViewerViewModel
    let showQR: () -> Void
    @State private var targeted = false

    var body: some View {
        surface
            .overlay {
                if targeted && model.source != nil {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                model.acceptDrop(urls)
            } isTargeted: { targeted = $0 }
    }

    @ViewBuilder private var surface: some View {
        if let source = model.pending ?? model.source {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Label(source.lastPathComponent, systemImage: "cube")
                        .font(.headline).lineLimit(1).truncationMode(.middle).help(source.path)
                    if model.temporary && model.needsSaving {
                        Label("Temporary · Export to keep", systemImage: "clock").foregroundStyle(.orange)
                    } else if model.needsSaving || model.hasReferences {
                        Label("Unsaved changes", systemImage: "pencil").foregroundStyle(.orange)
                    }
                    Spacer()
                    if !model.status.isEmpty {
                        Text(model.status).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(2).textSelection(.enabled)
                    }
                    if model.pending != nil { ProgressView().controlSize(.small) }
                    openButton
                }.padding(.horizontal, 18).padding(.vertical, 10)
                Divider()
                HSplitView {
                    ViewerSurface(web: model.web).frame(minWidth: 350)
                    ViewerControls(model: model, showQR: showQR).frame(minWidth: 260, idealWidth: 300, maxWidth: 360)
                }
            }
        } else {
            WorkspacePlaceholder(
                symbol: "view.3d",
                title: "Drop a 3D model here",
                detail: Text(verbatim: ViewerViewModel.formats.map { $0.uppercased() }.joined(separator: " · ")),
                dropTargeted: targeted
            ) {
                if !model.status.isEmpty { Text(model.status).textSelection(.enabled) }
                openButton.buttonStyle(.borderedProminent)
            }
            .padding(22)
        }
    }

    private var openButton: some View {
        Button("Open model…", systemImage: "folder") {
            model.chooseModel()
        }
        .accessibilityIdentifier("viewer.open")
    }
}

private struct ViewerSurface: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}


private struct ViewerControls: View {
    @ObservedObject var model: ViewerViewModel
    let showQR: () -> Void
    @State private var display = "Texture"
    @State private var tool = "Orbit camera"
    @State private var length = ""
    @State private var document = "Orthographic view"
    @State private var direction = "Front"
    @State private var slice = 50.0
    @State private var scaleBar = true
    @State private var resolution = "1200"
    @State private var rotations = ["x": "0", "y": "0", "z": "0"]

    private func text(_ key: String) -> String { model.viewerState[key] as? String ?? "" }
    private func flag(_ key: String) -> Bool { model.viewerState[key] as? Bool ?? false }
    private func options(_ values: [String]) -> some View {
        ForEach(values, id: \.self) { value in Text(LocalizedStringKey(value)).tag(value) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox("Display") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Display", selection: $display) {
                            options(["Texture", "Solid", "Wireframe", "Texture + wireframe"])
                        }.labelsHidden().onChange(of: display) { model.control("display", value: display) }
                        if !text("extents").isEmpty { Text(verbatim: text("extents")).font(.caption.monospacedDigit()) }
                        Button("Fit model", systemImage: "arrow.up.left.and.arrow.down.right") { model.control("fit") }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Calibration") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: text("calibration")).font(.callout.weight(.medium))
                        Button("By distance", systemImage: "ruler") { tool = "Calibrate" }
                            .accessibilityIdentifier("model.distance")
                        Button("QR markers", systemImage: "qrcode.viewfinder", action: showQR)
                            .disabled(model.source?.pathExtension.lowercased() != "obj" || !model.canExport || model.exporting)
                            .accessibilityIdentifier("model.qr")
                        Text("QR calibration requires an OBJ with a texture.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Interaction") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Interaction", selection: $tool) {
                            options(["Orbit camera", "Measure distance", "Calibrate", "Rotate model"])
                        }.labelsHidden().onChange(of: tool) { model.control("tool", value: tool) }
                        if !text("hint").isEmpty { Text(verbatim: text("hint")).font(.caption).foregroundStyle(.secondary) }
                        if tool == "Measure distance" || tool == "Calibrate" {
                            Text(verbatim: text("reading")).monospacedDigit()
                            Button("Remove last point") { model.control("back") }.disabled(!flag("canBack"))
                        }
                        if tool == "Calibrate" {
                            HStack {
                                TextField("Reference", text: $length).textFieldStyle(.roundedBorder)
                                Text("cm")
                            }
                            Button(flag("editing") ? "Update reference" : "Add reference") {
                                model.control("add-reference", value: length)
                                length = ""
                            }.disabled(!flag("canAdd"))
                            if let refs = model.viewerState["references"] as? [String] {
                                ForEach(Array(refs.enumerated()), id: \.offset) { index, reference in
                                    HStack {
                                        Button(reference) { model.control("reference-show", index: index) }
                                        Spacer()
                                        Button { model.control("reference-remove", index: index) } label: { Image(systemName: "xmark.circle") }
                                            .help("Remove reference")
                                    }
                                }
                            }
                            if !text("mean").isEmpty { Text(verbatim: text("mean")).font(.caption) }
                            if !text("spread").isEmpty { Text(verbatim: text("spread")).font(.caption) }
                            Button("Apply calibration") { model.control("apply") }.disabled(!flag("canApply"))
                        }
                        if tool == "Rotate model" {
                            Text("Model rotation (°)").font(.caption)
                            HStack {
                                ForEach(["x", "y", "z"], id: \.self) { axis in
                                    VStack {
                                        Text(axis.uppercased()).font(.caption)
                                        TextField(axis.uppercased(), text: Binding(
                                            get: { rotations[axis] ?? "0" },
                                            set: { rotations[axis] = $0 }
                                        )).textFieldStyle(.roundedBorder).onSubmit {
                                            model.control(axis, value: rotations[axis] ?? "0")
                                        }
                                    }
                                }
                            }
                        }
                        HStack {
                            Button("Undo edit") { model.control("undo") }.disabled(!flag("canUndo"))
                            Button("Redo edit") { model.control("redo") }.disabled(!flag("canRedo"))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Front orientation") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Orbit to the desired view, then set it as the front. Export the model to keep this orientation.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Set current view as front") { model.control("set-front") }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Scientific illustration") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Scientific illustration", selection: $document) {
                            options(["Orthographic view", "Multiview plate", "Cross section", "Silhouette", "Profile"])
                        }.labelsHidden().onChange(of: document) { model.control("doc", value: document) }
                        Picker("View direction", selection: $direction) {
                            options(["Front", "Back", "Right", "Left", "Top", "Bottom"])
                        }.onChange(of: direction) { model.control("direction", value: direction) }
                        if document == "Cross section" {
                            Text("Section position")
                            Slider(value: $slice, in: 1...99).onChange(of: slice) { model.control("slice", value: slice) }
                        }
                        Toggle("Scale bar (cm)", isOn: $scaleBar)
                            .disabled(!flag("calibrated"))
                            .onChange(of: scaleBar) { model.control("bar", value: scaleBar) }
                        Picker("Pixels per view", selection: $resolution) {
                            Text("1200 × 1200").tag("1200")
                            Text("2400 × 2400").tag("2400")
                        }.onChange(of: resolution) { model.control("resolution", value: resolution) }
                        HStack {
                            Button("Preview") { model.control("preview") }
                            Button("Export PNG…") { model.control("illustrate") }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(12)
        }
        .background(.bar)
        .onAppear {
            if !text("tool").isEmpty { tool = text("tool") }
            if !text("display").isEmpty { display = text("display") }
            if !text("document").isEmpty { document = text("document") }
            if !text("direction").isEmpty { direction = text("direction") }
            if let value = Double(text("slice")) { slice = value }
            if model.viewerState["scaleBar"] != nil { scaleBar = flag("scaleBar") }
            if !text("resolution").isEmpty { resolution = text("resolution") }
            for axis in ["x", "y", "z"] where !text(axis).isEmpty { rotations[axis] = text(axis) }
        }
        .onChange(of: text("tool")) {
            if !text("tool").isEmpty { tool = text("tool") }
        }
        .onChange(of: model.sourceRevision) { tool = "Orbit camera" }
        .onChange(of: text("referenceLength")) {
            if flag("editing") { length = text("referenceLength") }
        }
        .onChange(of: text("x") + "," + text("y") + "," + text("z")) {
            for axis in ["x", "y", "z"] { rotations[axis] = text(axis) }
        }
    }
}
