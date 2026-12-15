import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct ViewerTabView: View {
    @ObservedObject var model: ViewerViewModel
    @State private var targeted = false

    var body: some View {
        surface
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
                    Spacer()
                    if !model.status.isEmpty {
                        Text(model.status).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(2).textSelection(.enabled)
                    }
                    if model.pending != nil { ProgressView().controlSize(.small) }
                    openButton
                }.padding(.horizontal, 18).padding(.vertical, 10)
                Divider()
                ViewerSurface(web: model.web)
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
            let panel = NSOpenPanel()
            panel.allowedContentTypes = ViewerViewModel.formats.compactMap { UTType(filenameExtension: $0) }
            if panel.runModal() == .OK, let url = panel.url { model.open(url) }
        }
        .accessibilityIdentifier("viewer.open")
    }
}

private struct ViewerSurface: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
