import WebKit
import SwiftUI
import UniformTypeIdentifiers

/// Only serves the built-in viewer and model resources inside the chosen directory.
final class ViewerResources: NSObject, WKURLSchemeHandler {
    var source: URL?
    var key = UUID().uuidString {
        didSet { companions.removeAll() }
    }
    private(set) var companions = Set<URL>()
    private var promptedKey: String?
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "local" else { throw URLError(.badURL) }
            let parts = url.pathComponents.dropFirst()
            let file: URL
            if parts.count == 1, ["viewer.html", "viewer.js"].contains(parts.first),
               let asset = Bundle.main.url(forResource: parts.first, withExtension: nil) { file = asset }
            else {
                guard parts.first == key, let source else { throw URLError(.fileDoesNotExist) }
                let base = source.deletingLastPathComponent().resolvingSymlinksInPath()
                file = base.appendingPathComponent(parts.dropFirst().joined(separator: "/")).standardizedFileURL.resolvingSymlinksInPath()
                guard file.path.hasPrefix(base.path + "/") else { throw URLError(.noPermissionsToReadFile) }
            }
            let data: Data
            do { data = try Data(contentsOf: file, options: .mappedIfSafe) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError && promptedKey != key {
                promptedKey = key
                guard let folder = source?.deletingLastPathComponent(), Self.grantFolder(folder) else { throw error }
                data = try Data(contentsOf: file, options: .mappedIfSafe)
            }
            if parts.first == key, source?.pathExtension.lowercased() == "obj",
               ["mtl", "png", "jpg", "jpeg", "tif", "tiff", "bmp", "webp", "exr"].contains(file.pathExtension.lowercased()) {
                companions.insert(file)
            }
            let mime = file.pathExtension == "js" ? "text/javascript" : UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }
    static func grantFolder(_ folder: URL) -> Bool {
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.message = "Choose the model folder to allow access to its companion files."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        return panel.runModal() == .OK && panel.url?.standardizedFileURL == folder.standardizedFileURL
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

@MainActor
private final class ViewerBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var owner: ViewerViewModel?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let owner else { replyHandler(nil, "Viewer closed"); return }
        owner.userContentController(controller, didReceive: message, replyHandler: replyHandler)
    }
}

@MainActor
final class ViewerViewModel: NSObject, ObservableObject, WKNavigationDelegate {
    static let formats = ["obj","glb","gltf","ply","stl","usdz","3mf"]
    let resources = ViewerResources()
    let web: WKWebView
    @Published private(set) var sourceRevision = 0
    @Published private(set) var source: URL?
    @Published private(set) var sourceFiles: [URL] = []
    struct ModelExport: Equatable {
        let file: URL
        let assets: [URL]
        let revision: Int
        var files: [URL] { [file] + assets }
    }

    @Published var exportFormat = "obj"
    @Published private(set) var lastExport: ModelExport?
    @Published private(set) var exporting = false
    @Published private(set) var exportStatus = ""
    @Published private(set) var temporary = false
    private var revision: Int { viewerState["revision"] as? Int ?? 0 }
    var exportOutdated: Bool { lastExport.map { $0.revision != revision } ?? false }
    var needsSaving: Bool { temporary && (lastExport == nil || exportOutdated) }
    var calibrated: Bool { viewerState["calibrated"] as? Bool == true }

    func chooseModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.formats.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    @Published var status = ""
    @Published private(set) var viewerState: [String: Any] = [:]
    @Published private(set) var pending: URL?
    var canExport: Bool { ready && source != nil && pending == nil }
    @Published private var ready = false
    private var automatic = false

    override init() {
        let config = WKWebViewConfiguration()
        let language = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en"
        if let path = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language),
           let strings = NSDictionary(contentsOfFile: path),
           let data = try? JSONSerialization.data(withJSONObject: strings),
           let json = String(data: data, encoding: .utf8) {
            let script = WKUserScript(source: "window.ipaStrings = " + json, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            config.userContentController.addUserScript(script)
        }
        let nativeScript = WKUserScript(source: "window.ipaNative = true; document.documentElement.setAttribute('data-native', 'true');", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(nativeScript)
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(resources, forURLScheme: "ipaasset")
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        let bridge = ViewerBridge()
        bridge.owner = self
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "ipa")
        web.navigationDelegate = self
        web.load(URLRequest(url: URL(string: "ipaasset://local/viewer.html")!))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Never imply that in-memory edits survived a WebKit process restart.
        ready = false
        resources.key = UUID().uuidString
        pending = nil
        source = nil
        sourceFiles = []
        lastExport = nil
        exportStatus = ""
        temporary = false
        viewerState = [:]
        sourceRevision += 1
        status = String(localized: "The viewer restarted. Reopen the last saved model. Unsaved edits were lost.")
        webView.load(URLRequest(url: URL(string: "ipaasset://local/viewer.html")!))
    }

    @discardableResult
    func acceptDrop(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let file = urls.first, file.isFileURL,
              !file.hasDirectoryPath, Self.formats.contains(file.pathExtension.lowercased()) else { return false }
        open(file)
        return true
    }

    func open(_ url: URL, automatic: Bool = false) {
        guard !exporting else { return }
        status = ""
        pending = url
        self.automatic = automatic
        resources.source = url
        resources.key = UUID().uuidString
        load()
    }

    func control(_ id: String, value: Any? = nil, index: Int? = nil) {
        Task {
            do {
                _ = try await web.callAsyncJavaScript("await window.ipaControl(id, value, index)",
                    arguments: ["id": id, "value": value ?? NSNull(), "index": index ?? NSNull()],
                    in: nil, contentWorld: .page)
            } catch { status = error.localizedDescription }
        }
    }

    func export(format: String) {
        guard canExport, !exporting, Self.formats.contains(format) else { return }
        exporting = true
        exportStatus = ""
        Task {
            defer { exporting = false }
            do {
                _ = try await web.callAsyncJavaScript(
                    "await window.ipaExport(format);",
                    arguments: ["format": format], in: nil, contentWorld: .page)
            } catch { exportStatus = error.localizedDescription }
        }
    }

    private func load() {
        guard ready, let pending else { return }
        let key = resources.key
        let path = URL(string: "ipaasset://local")!.appendingPathComponent(key).appendingPathComponent(pending.lastPathComponent)
        let arguments: [String: Any] = ["path": path.absoluteString, "calibrated": automatic]
        Task {
            guard key == resources.key else { return }
            defer { if key == resources.key { self.pending = nil } }
            do {
                let result = try await web.callAsyncJavaScript("return await window.ipaOpen(path, calibrated)", arguments: arguments, in: nil, contentWorld: .page)
                guard key == resources.key else { return }
                if result as? Bool == true {
                    lastExport = nil
                    exportStatus = ""
                    exportFormat = "obj"
                    temporary = isTemporary(pending)
                    sourceFiles = [pending] + resources.companions.sorted { $0.path < $1.path }
                    source = pending
                    sourceRevision += 1
                }
                else if let message = result as? String { status = message }
            } catch { if key == resources.key { status = error.localizedDescription } }
        }
    }

    private func isTemporary(_ url: URL) -> Bool {
        let base = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        return url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(base + "/IPA-Reconstruction-")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.host == "local",
              let info = message.body as? [String: Any], let action = info["action"] as? String else { replyHandler(nil, "Invalid viewer request"); return }
        if action == "viewerState", let state = info["state"] as? [String: Any] {
            viewerState = state
            replyHandler(true, nil)
            return
        }
        if action == "viewerStatus", let text = info["text"] as? String {
            if exporting {
                exportStatus = text == String(localized: "Model saved.") ? "" : text
            } else {
                status = text
            }
            replyHandler(true, nil)
            return
        }
        if action == "ready" { ready = true; replyHandler(true, nil); load(); return }
        if action == "confirm" {
            let alert = NSAlert()
            alert.messageText = info["text"] as? String ?? ""
            if let ext = info["ext"] as? String, let source, !isTemporary(source), ext == source.pathExtension.lowercased() {
                alert.informativeText = source.lastPathComponent
                alert.addButton(withTitle: String(localized: "New version…"))
                alert.addButton(withTitle: String(localized: "Replace original…"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                switch alert.runModal() {
                case .alertFirstButtonReturn: replyHandler("copy", nil)
                case .alertSecondButtonReturn: replyHandler("replace", nil)
                default: replyHandler(false, nil)
                }
            } else {
                alert.addButton(withTitle: String(localized: "Continue"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                replyHandler(alert.runModal() == .alertFirstButtonReturn, nil)
            }
            return
        }
        guard action == "save", canExport, let source, let ext = info["ext"] as? String,
              (Self.formats + ["png"]).contains(ext), let payload = info["data"] as? String, let data = Data(base64Encoded: payload), !data.isEmpty else { replyHandler(nil, "Invalid export"); return }
        let panel = NSSavePanel()
        panel.directoryURL = isTemporary(source)
            ? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            : source.deletingLastPathComponent()
        // The system save panel confirms overwrites and grants sandbox access.
        if info["replace"] as? Bool == true, ext == source.pathExtension.lowercased() {
            panel.directoryURL = source.deletingLastPathComponent()
            panel.nameFieldStringValue = source.lastPathComponent
        } else {
            panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + (isTemporary(source) ? "." : "-edited.") + ext
        }
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        guard panel.runModal() == .OK, let destination = panel.url else { replyHandler(false, nil); return }
        var created: [URL] = []
        do {
            for (name, encoded) in info["assets"] as? [String: String] ?? [:] {
                guard name == URL(fileURLWithPath: name).lastPathComponent, name.hasPrefix("ipa-"), let bytes = Data(base64Encoded: encoded) else { throw CocoaError(.fileWriteInvalidFileName) }
                let url = destination.deletingLastPathComponent().appendingPathComponent(name)
                do { try bytes.write(to: url, options: .withoutOverwriting) }
                catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError {
                    guard ViewerResources.grantFolder(destination.deletingLastPathComponent()) else { throw error }
                    try bytes.write(to: url, options: .withoutOverwriting)
                }
                created.append(url)
            }
            try data.write(to: destination, options: .atomic)
            if destination.standardizedFileURL == source.standardizedFileURL, let lastExport {
                sourceFiles = lastExport.files
                sourceRevision += 1
            }
            if ext != "png" {
                lastExport = ModelExport(file: destination, assets: created.sorted { $0.path < $1.path }, revision: revision)
            }
            replyHandler(true, nil)
        } catch {
            for url in created { try? FileManager.default.removeItem(at: url) }
            replyHandler(nil, error.localizedDescription)
        }
    }
}
