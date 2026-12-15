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
            if parts.first == key, ["obj","gltf","glb"].contains(source?.pathExtension.lowercased() ?? ""),
               file.standardizedFileURL != source?.standardizedFileURL.resolvingSymlinksInPath() {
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
    var needsSaving: Bool { lastExport == nil ? temporary || revision != 0 : exportOutdated }
    var hasReferences: Bool { !(viewerState["references"] as? [String] ?? []).isEmpty }
    private var destination: URL?
    var chooseExport: (URL, String, Bool, String) -> URL? = ViewerViewModel.chooseDestination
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
        if source != nil && needsSaving {
            let alert = NSAlert()
            alert.messageText = String(localized: "Unsaved changes")
            alert.informativeText = String(localized: "Opening another model will discard changes that have not been exported.")
            alert.addButton(withTitle: String(localized: "Keep current model"))
            alert.addButton(withTitle: String(localized: "Discard changes"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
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
            defer { exporting = false; destination = nil }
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
        if action == "confirm", let ext = info["ext"] as? String, Self.formats.contains(ext), let source {
            destination = chooseExport(source, ext, temporary, info["text"] as? String ?? "")
            replyHandler(destination != nil, nil)
            return
        }
        if action == "confirm" {
            let alert = NSAlert()
            alert.messageText = info["text"] as? String ?? ""
            alert.addButton(withTitle: String(localized: "Continue"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            replyHandler(alert.runModal() == .alertFirstButtonReturn, nil)
            return
        }
        guard action == "save", canExport, let source, let ext = info["ext"] as? String,
              (Self.formats + ["png"]).contains(ext), let payload = info["data"] as? String, let data = Data(base64Encoded: payload), !data.isEmpty else { replyHandler(nil, "Invalid export"); return }
        let target = ext == "png" ? chooseExport(source, ext, temporary, "") : destination
        guard let target else { replyHandler(false, nil); return }
        do {
            if ext == "obj" {
                lastExport = try Self.writeOBJ(data, assets: info["assets"] as? [String: String] ?? [:],
                                              folder: target, revision: revision)
            } else {
                try data.write(to: target, options: .atomic)
                if ext != "png" {
                    let result = ModelExport(file: target, assets: [], revision: revision)
                    lastExport = result
                    if target.standardizedFileURL == source.standardizedFileURL {
                        sourceFiles = result.files
                        sourceRevision += 1
                    }
                }
            }
            replyHandler(true, nil)
        } catch { replyHandler(nil, error.localizedDescription) }
    }

    private static func chooseDestination(_ source: URL, ext: String, temporary: Bool, warning: String) -> URL? {
        let parent = temporary ? URL.documentsDirectory : source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent
        if ext == "obj" {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.directoryURL = parent
            panel.prompt = String(localized: "Export")
            panel.message = String(localized: "Choose a destination for a new OBJ folder.") + "\n" + warning
            let field = NSTextField(string: stem)
            field.frame.size = NSSize(width: 320, height: 24)
            field.placeholderString = String(localized: "Folder name")
            panel.accessoryView = field
            panel.isAccessoryViewDisclosed = true
            while panel.runModal() == .OK, let directory = panel.url {
                let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let folder = directory.appendingPathComponent(name, isDirectory: true)
                if !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
                   !FileManager.default.fileExists(atPath: folder.path) { return folder }
                let alert = NSAlert()
                alert.messageText = String(localized: "Choose a valid, unused folder name.")
                alert.runModal()
            }
            return nil
        }
        var replace = false
        if ext != "png" {
            let alert = NSAlert()
            alert.messageText = warning
            let same = !temporary && ext == source.pathExtension.lowercased()
            alert.addButton(withTitle: same ? String(localized: "New version…") : String(localized: "Continue"))
            if same { alert.addButton(withTitle: String(localized: "Replace original…")) }
            alert.addButton(withTitle: String(localized: "Cancel"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn where same: replace = true
            default: return nil
            }
        }
        let panel = NSSavePanel()
        panel.directoryURL = parent
        panel.nameFieldStringValue = replace ? source.lastPathComponent : stem + (temporary ? "." : "-edited.") + ext
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func writeOBJ(_ data: Data, assets: [String: String], folder: URL, revision: Int) throws -> ModelExport {
        let fm = FileManager.default
        let staging = folder.deletingLastPathComponent().appendingPathComponent(".ipa-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        guard assets["materials.mtl"] != nil else { throw CocoaError(.fileReadCorruptFile) }
        let filename = folder.lastPathComponent + ".obj"
        try data.write(to: staging.appendingPathComponent(filename), options: .withoutOverwriting)
        if assets.count > 1 {
            try fm.createDirectory(at: staging.appendingPathComponent("Textures"), withIntermediateDirectories: false)
        }
        for (name, encoded) in assets {
            guard name == "materials.mtl" || name.range(of: #"^Textures/material[0-9]+-(map|normalMap|alphaMap)\.png$"#, options: .regularExpression) != nil,
                  let bytes = Data(base64Encoded: encoded), !bytes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            try bytes.write(to: staging.appendingPathComponent(name), options: .withoutOverwriting)
        }
        try fm.moveItem(at: staging, to: folder)
        return ModelExport(file: folder.appendingPathComponent(filename),
                           assets: assets.keys.sorted().map { folder.appendingPathComponent($0) }, revision: revision)
    }
}
