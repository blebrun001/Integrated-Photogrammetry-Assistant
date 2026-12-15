import SwiftUI
import XCTest
import RealityKit
import PDFKit
import Vision
import WebKit
@testable import IPA

final class WorkspaceTests: XCTestCase {
    func testRenamerPreservesGeometryAndBacksUpOriginal() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = parent.appendingPathComponent("sample")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let original = "mtllib 12.mtl\nv 12.5 0 0\nf 1 2 12\nusemtl 12\n# 12\n"
        try original.write(to: folder.appendingPathComponent("12.obj"), atomically: true, encoding: .utf8)
        try "newmtl 12\nmap_Kd 12.png\n".write(to: folder.appendingPathComponent("12.mtl"), atomically: true, encoding: .utf8)
        let renamer = OBJRenamer()
        XCTAssertFalse(try renamer.preview(in: folder, oldName: "12", newName: "bone").isEmpty)
        let result = renamer.renameModels(in: folder, oldName: "12", newName: "bone")
        XCTAssertFalse(result.first?.contains("failed") ?? true, result.joined(separator: "\n"))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("bone.obj"), encoding: .utf8), "mtllib bone.mtl\nv 12.5 0 0\nf 1 2 12\nusemtl bone\n# 12\n")
        let backup = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("sample-backup-") })
        XCTAssertEqual(try String(contentsOf: backup.appendingPathComponent("12.obj"), encoding: .utf8), original)
    }

    func testRenamerRejectsCollisionWithoutChangingFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("12.obj"))
        try Data().write(to: folder.appendingPathComponent("bone.obj"))
        let renamer = OBJRenamer()
        XCTAssertThrowsError(try renamer.preview(in: folder, oldName: "12", newName: "bone"))
        XCTAssertTrue(renamer.renameModels(in: folder, oldName: "12", newName: "bone").first?.contains("collision") ?? false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("12.obj").path))
    }

    @MainActor
    func testGLTFCollectsExternalBufferWithRelativePath() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("data"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mesh.gltf")
        let json = #"{"asset":{"version":"2.0"},"buffers":[{"uri":"data/mesh.data","byteLength":36}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}],"scene":0}"#
        try json.write(to: file, atomically: true, encoding: .utf8)
        let values: [Float] = [0,0,0, 1,0,0, 0,1,0]
        try values.withUnsafeBufferPointer { try Data(buffer: $0).write(to: folder.appendingPathComponent("data/mesh.data")) }
        let viewer = ViewerViewModel()
        viewer.open(file)
        for _ in 0..<100 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(Set(viewer.sourceFiles.map { $0.path }), Set([file.path, folder.appendingPathComponent("data/mesh.data").path]))
    }

    @MainActor
    func testViewerLoadsLocalOBJAndCalibrationStatus() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let viewer = ViewerViewModel()
        viewer.web.frame = CGRect(x: 0, y: 0, width: 800, height: 500)
        viewer.open(url, automatic: true)
        var message = ""
        for _ in 0..<100 {
            message = (try? await viewer.web.evaluateJavaScript("document.querySelector('#status')?.textContent") as? String) ?? ""
            if message == "Model loaded." { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(message, "Model loaded.", viewer.status)
        let state = try await viewer.web.evaluateJavaScript("document.getElementById('calibration').textContent") as? String
        XCTAssertEqual(state, "Calibrated · Auto Scale")
    }

    @MainActor
    func testCompanionsAndModelChange() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let material = folder.appendingPathComponent("clay.mtl")
        let mesh = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
        try "newmtl clay\nKd 1 0 0\n".write(to: material, atomically: true, encoding: .utf8)
        let viewer = ViewerViewModel()
        for name in ["first.obj", "second.obj"] {
            let file = folder.appendingPathComponent(name)
            let prefix = name == "first.obj" ? "mtllib clay.mtl\nusemtl clay\n" : ""
            try (prefix + mesh).write(to: file, atomically: true, encoding: .utf8)
            viewer.open(file)
            for _ in 0..<100 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(viewer.sourceFiles.map(\.lastPathComponent), prefix.isEmpty ? [name] : [name, "clay.mtl"])
            XCTAssertEqual(viewer.exportFormat, "obj")
            XCTAssertFalse(viewer.needsSaving)
            viewer.exportFormat = "glb"
        }
    }

    @MainActor
    func testReconstructionFromPhotoSelection() async throws {
        guard let path = ProcessInfo.processInfo.environment["IPA_CAPTURE_FIXTURE"] else {
            throw XCTSkip("Set TEST_RUNNER_IPA_CAPTURE_FIXTURE to a photogrammetry image folder.")
        }
        let photos = PhotoSession()
        await photos.add([URL(fileURLWithPath: path, isDirectory: true)])
        while photos.isAnalyzing { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertGreaterThan(photos.photos.count, 10)
        photos.select(Array(photos.photos.indices), enabled: true)
        photos.photos[0].selected = false
        let input = photos.selected
        XCTAssertEqual(input.count, photos.photos.count - 1)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var result: URL?
        var failure: String?
        let format = ProcessInfo.processInfo.environment["IPA_CAPTURE_FORMAT"] ?? "USDZ"
        var events = [String]()
        await PhotogrammetryManager.shared.startCapture(photos: input, outputFolder: folder, fileName: "fixture",
            detail: .preview, sampleOrdering: .unordered, featureSensitivity: .normal, exportFormat: format,
            maskMode: .include, compressImages: format == "OBJ", compressionQuality: 0.9, onEvent: { events.append($0) },
            onProgressUpdate: { _ in }, onCompletion: { result = $0 }, onError: { failure = $0 })
        XCTAssertNil(failure, events.suffix(5).joined(separator: "\n"))
        let model = try XCTUnwrap(result)
        XCTAssertGreaterThan(try Data(contentsOf: model).count, 100)
        if format == "OBJ" {
            let map = try XCTUnwrap(AutoScaleViewModel.diffuseTexture(for: model))
            XCTAssertEqual(map.pathExtension.lowercased(), "jpg")
            XCTAssertNotNil(NSImage(contentsOf: map))
        }
        let viewer = ViewerViewModel()
        viewer.open(model)
        for _ in 0..<200 {
            let status = try? await viewer.web.evaluateJavaScript("document.getElementById('status').textContent") as? String
            if status == "Model loaded." { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Generated \(format) failed to open: \(viewer.status)")
    }

    func testMarkerCornersInterpolateInsideLargeUVTriangles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: url) }
        try "v 0 0 0\nv 10 0 0\nv 0 10 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n".write(to: url, atomically: true, encoding: .utf8)
        let corners = [CGPoint(x: 10, y: 20),CGPoint(x: 20, y: 20),CGPoint(x: 20, y: 10),CGPoint(x: 10, y: 10)]
        let result = try OBJMeshAnalyzer().measureDistance(objURL: url, boundingBox: .zero, textureSize: CGSize(width: 100, height: 100), corners: corners)
        XCTAssertEqual(result.distance, sqrt(2), accuracy: 1e-6)
    }

    func testPrintedMarkersUseExpectedPhysicalSizeAndAreRecognizable() throws {
        let document = try XCTUnwrap(PDFDocument(data: MarkerSheet.pdf(sideCM: 2)))
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        let image = page.thumbnail(of: NSSize(width: bounds.width*2, height: bounds.height*2), for: .mediaBox)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let options = BarcodeDetector.DetectionOptions(useTiling: false, tileDimension: 0, overlap: 0, deduplicationTolerance: 0)
        let result = try BarcodeDetector().detectBarcodes(in: cg, symbologies: [.microQR], options: options)
        let region = try XCTUnwrap(result.regions.first)
        XCTAssertEqual(region.text, "1")
        XCTAssertEqual(region.boundingBox.width / CGFloat(cg.width) * 21, 2, accuracy: 0.1)
    }

    @MainActor
    func testReviewPreservesManualChoicesAndRejectsUnreadableFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appendingPathComponent("a.png")
        let bad = folder.appendingPathComponent("b.png")
        let pixel = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg=="))
        try pixel.write(to: good)
        try Data().write(to: bad)
        let session = PhotoSession()
        await session.add([good,good])
        session.select([0], enabled: false)
        session.analyze()
        await session.add([bad])
        while session.isAnalyzing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.photos.count, 2)
        XCTAssertNotNil(session.photos[0].preview)
        XCTAssertTrue(session.photos[1].unreadable)
        XCTAssertTrue(session.selected.isEmpty)
        session.select([0,1], enabled: true)
        session.applyExclusion()
        XCTAssertEqual(session.selected, [good])
        XCTAssertTrue(PhotoSession().photos.isEmpty)
    }

    @MainActor
    func testViewerOnSpecimen() async throws {
        guard let path = ProcessInfo.processInfo.environment["IPA_MODEL_FIXTURE"] else {
            throw XCTSkip("Set TEST_RUNNER_IPA_MODEL_FIXTURE to an OBJ file.")
        }
        let viewer = ViewerViewModel()
        viewer.web.frame = CGRect(x: 0, y: 0, width: 1100, height: 700)
        let url = URL(fileURLWithPath: path)
        viewer.open(url)
        for _ in 0..<300 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(viewer.source, url, viewer.status)
        let result = try await viewer.web.evaluateJavaScript("""
        (() => {
            document.querySelector('[data-mode="Calibrate"]').click();
            const canvas = document.querySelector('canvas'), rect = canvas.getBoundingClientRect();
            for (let x = 0.2; x < 0.8; x += 0.04) {
                canvas.dispatchEvent(new PointerEvent('pointerdown', {clientX:rect.width*x, clientY:rect.height/2}));
                if (!document.querySelector('#add').disabled) break;
            }
            document.querySelector('#length').value = '2';
            document.querySelector('#add').click();
            document.querySelector('#apply').click();
            return !document.querySelector('#undo').disabled && !document.querySelector('#bar').disabled;
        })()
        """) as? Bool
        XCTAssertEqual(result, true)
        if let output = ProcessInfo.processInfo.environment["IPA_EXPORT_FIXTURE"] {
            let folder = URL(fileURLWithPath: output, isDirectory: true)
            viewer.chooseExport = { _, ext, _, _ in
                folder.appendingPathComponent(ext == "obj" ? "Specimen" : "Multiview.png")
            }
            viewer.export(format: "obj")
            for _ in 0..<1200 where viewer.exporting { try await Task.sleep(for: .milliseconds(50)) }
            let exported = try XCTUnwrap(viewer.lastExport, viewer.exportStatus)
            XCTAssertNotNil(AutoScaleViewModel.diffuseTexture(for: exported.file))
            _ = try await viewer.web.callAsyncJavaScript("""
                document.getElementById('doc').value = 'Multiview plate';
                document.getElementById('bar').checked = true;
                await document.getElementById('illustrate').onclick();
                """, arguments: [:], in: nil, contentWorld: .page)
            XCTAssertNotNil(NSImage(contentsOf: folder.appendingPathComponent("Multiview.png")), viewer.status)
            viewer.open(exported.file)
            for _ in 0..<300 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(viewer.source?.path, exported.file.path, viewer.status)
        }
    }

    @MainActor
    func testNativeWorkspaceLayout() async throws {
        let session = PhotoSession()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try XCTUnwrap(NSImage(systemSymbolName: "cube", accessibilityDescription: nil))
        let data = try XCTUnwrap(image.tiffRepresentation)
        for i in 1...8 { try data.write(to: folder.appendingPathComponent("object-\(i).tiff")) }
        await session.add([folder])
        while session.isAnalyzing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.photos.count, 8)
        let review = NSHostingView(rootView: PhotoReview(session: session, chooseModel: {}, markers: {}))
        review.frame = NSRect(x: 0, y: 0, width: 920, height: 650)
        review.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(review.fittingSize.width, 920)
        let bitmap = try XCTUnwrap(review.bitmapImageRepForCachingDisplay(in: review.bounds))
        review.cacheDisplay(in: review.bounds, to: bitmap)
        let picture = NSImage(size: review.bounds.size)
        picture.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: picture)
        attachment.name = "Review"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testMarkerSheetToScaledOBJ() throws {
        let scale = AutoScaleViewModel()
        XCTAssertEqual(scale.selectedMarker.sideLengthCentimeters, scale.sheetSide)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("page.obj")
        // A4 at half size. One detected marker must restore a width of 21 cm.
        let mesh = """
        v 0 0 0
        v 10.5 0 0
        v 10.5 14.85 0
        v 0 14.85 0
        vt 0 0
        vt 1 0
        vt 1 1
        vt 0 1
        f 1/1 2/2 3/3 4/4
        """
        try mesh.write(to: source, atomically: true, encoding: .utf8)
        for side in [0.5, 1, 2, 3] {
            scale.sheetSide = side
            let diagonal = try XCTUnwrap(scale.currentDiagonalValue)
            XCTAssertEqual(diagonal, side * sqrt(2), accuracy: 1e-12)
            let pdf = MarkerSheet.pdf(sideCM: side)
            let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
            attachment.name = "IPA-MicroQR-\(side)cm.pdf"
            attachment.lifetime = .keepAlways
            add(attachment)
            let page = try XCTUnwrap(PDFDocument(data: pdf)?.page(at: 0))
            let bounds = page.bounds(for: .mediaBox)
            XCTAssertEqual(bounds.width * 2.54 / 72, 21, accuracy: 0.001)
            XCTAssertEqual(bounds.height * 2.54 / 72, 29.7, accuracy: 0.001)
            let image = page.thumbnail(of: CGSize(width: 2100, height: 2970), for: .mediaBox)
            let pixels = try XCTUnwrap(image.cgImageRepresentation)
            let size = CGSize(width: pixels.width, height: pixels.height)
            for mode in [AutoScaleViewModel.DetectionMode.automatic, .tiled] {
                let options = BarcodeDetector.DetectionOptions.recommended(for: pixels, mode: mode)
                let result = try BarcodeDetector().detectBarcodes(in: pixels, symbologies: [.microQR], options: options)
                let region = try XCTUnwrap(result.regions.first(where: { $0.text == "1" }), "Side \(side)")
                var errors: [Double] = []
                for code in result.regions where code.text == "1" {
                    let measured = try OBJMeshAnalyzer().measureDistance(objURL: source, boundingBox: code.boundingBox, textureSize: size, corners: code.corners)
                    errors.append(abs(diagonal / measured.distance / 2 - 1) * 100)
                    XCTAssertEqual(diagonal / measured.distance, 2, accuracy: 0.08, "Side \(side), corners \(code.corners)")
                }
                let summary = XCTAttachment(string: "mode=\(mode) side_cm=\(side) detected=\(errors.count) max_error_percent=\(errors.max() ?? 0)")
                summary.name = "MarkerAccuracy"
                summary.lifetime = .keepAlways
                add(summary)
                let measurement = try OBJMeshAnalyzer().measureDistance(objURL: source, boundingBox: region.boundingBox, textureSize: size, corners: region.corners)
                scale.uncalibratedDistance = measurement.distance
                let factor = try XCTUnwrap(scale.scaleFactor)
                XCTAssertEqual(factor, 2, accuracy: 0.08, "Side \(side)")
                let copy = try OBJScaler().scaleOBJ(file: source, uncalibrated: measurement.distance, real: diagonal, overwrite: false)
                let parsed = try OBJMeshAnalyzer().parseMesh(at: copy)
                XCTAssertEqual(parsed.vertices[1].x, 21, accuracy: 0.84)
                XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), mesh)
            }
        }
    }

    @MainActor
    func testScalePrecisionAndInputValidation() throws {
        let model = AutoScaleViewModel()
        for value in ["inf", "NaN", "2cm", "0", "-1", "1,3.8"] {
            model.customSideLength = value
            XCTAssertFalse(model.canAddCustomMarker)
        }
        model.customSideLength = "1,25"
        model.addCustomMarker()
        XCTAssertEqual(try XCTUnwrap(model.currentDiagonalValue), 1.25 * sqrt(2), accuracy: 1e-12)
        model.uncalibratedDistance = 1e12
        XCTAssertNotEqual(model.factorDescription, "0")
    }

    func testMaterialsAfterTextureCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mtl = dir.appendingPathComponent("sample.mtl")
        try "newmtl tex.png\nmap_Kd textures/tex.png\nnorm norm0.png\nmap_ao ao0.png\n".write(to: mtl, atomically: true, encoding: .utf8)
        try PhotogrammetryManager.updateMaterials(in: dir, renamed: ["tex.png": "tex.jpg"], removed: ["norm0.png","ao0.png"])
        XCTAssertEqual(try String(contentsOf: mtl, encoding: .utf8), "newmtl tex.png\nmap_Kd textures/tex.jpg\n")
    }

    @MainActor
    func testReviewHistoryAndClearDuringAnalysis() async throws {
        let session = PhotoSession()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try XCTUnwrap(NSImage(systemSymbolName: "cube", accessibilityDescription: nil))
        let data = try XCTUnwrap(image.tiffRepresentation)
        for i in 1...12 { try data.write(to: folder.appendingPathComponent("object-\(i).tiff")) }
        await session.add([folder])
        session.select([0,1], enabled: true)
        session.select([0,1], enabled: false)
        session.undoSelection()
        XCTAssertTrue(session.photos[0].manualSelection && session.photos[0].selected)
        session.select([0,1], enabled: nil)
        XCTAssertFalse(session.photos[0].manualSelection)
        session.clear()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(session.photos.isEmpty)
        XCTAssertFalse(session.canUndoSelection)
        XCTAssertFalse(session.isAnalyzing)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 12)
        let values = PhotoScores(energy: 100, light: 0.3, dark: 0.1)
        XCTAssertEqual(values.flags(0.4,0.2,0.2), ["Blur","Highlights"])
        XCTAssertEqual(values.flags(0.6,0.4,0.05), ["Shadows"])
    }

    @MainActor
    func testNativeNavigationWithoutPhotos() async throws {
        let navigation = MainView.Navigation()
        let host = NSHostingView(rootView: MainView(navigation: navigation)
            .environmentObject(LanguageManager())
            .environmentObject(PhotogrammetryViewModel())
            .environmentObject(AutoScaleViewModel())
            .environmentObject(OBJRenamerViewModel())
            .environmentObject(ReadmeGeneratorViewModel())
            .environmentObject(FolderStructureViewModel())
            .environmentObject(BoneFolderViewModel())
            .environmentObject(SettingsManager.instance))
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 750)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        var frames = Set<Data>()
        for step in [MainView.Step.photos, .viewer, .export, .tools] {
            if step == .tools { navigation.openTool(.markers) }
            else { navigation.step = step }
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertTrue(frames.insert(data).inserted, "Unchanged workspace at \(step)")
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "Workspace-\(step)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testViewerDropFailureAndRelease() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: file) }
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".write(to: file, atomically: true, encoding: .utf8)
        weak var released: ViewerViewModel?
        do {
            let viewer = ViewerViewModel()
            released = viewer
            XCTAssertFalse(viewer.acceptDrop([file,file]))
            XCTAssertFalse(viewer.acceptDrop([file.appendingPathExtension("txt")]))
            XCTAssertTrue(viewer.acceptDrop([file]))
            for _ in 0..<100 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(viewer.source, file)
            XCTAssertTrue(viewer.canExport)
            viewer.open(file.appendingPathExtension("obj"))
            for _ in 0..<100 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(viewer.source, file)
            XCTAssertTrue(viewer.canExport)
            XCTAssertFalse(viewer.status.isEmpty)
            viewer.webViewWebContentProcessDidTerminate(viewer.web)
            XCTAssertFalse(viewer.canExport)
            XCTAssertNil(viewer.source)
            viewer.open(file)
            for _ in 0..<100 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(viewer.source, file)
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(released)
    }
}

extension WorkspaceTests {
    @MainActor
    func testNativeExportRoundTrips() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.obj")
        try "mtllib clay.mtl\nv 0 0 0\nv 2 0 0\nv 0 2 0\nvt 0 0\nvt 1 0\nvt 0 1\nusemtl clay\nf 1/1 2/2 3/3\n".write(to: source, atomically: true, encoding: .utf8)
        try "newmtl clay\nmap_Kd clay.png\n".write(to: dir.appendingPathComponent("clay.mtl"), atomically: true, encoding: .utf8)
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jLn0AAAAASUVORK5CYII=")).write(to: dir.appendingPathComponent("clay.png"))
        let viewer = ViewerViewModel()
        viewer.chooseExport = { _, ext, _, _ in dir.appendingPathComponent(ext == "obj" ? "Spécimen 1" : "test." + ext) }
        func load(_ file: URL) async throws {
            viewer.open(file, automatic: true)
            for _ in 0..<200 where viewer.pending != nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(viewer.source?.path, file.path, viewer.status)
        }
        try await load(source)
        for ext in ViewerViewModel.formats {
            viewer.export(format: ext)
            for _ in 0..<400 where viewer.exporting { try await Task.sleep(for: .milliseconds(50)) }
            let result = try XCTUnwrap(viewer.lastExport, ext + " " + viewer.exportStatus + viewer.status)
            XCTAssertEqual(result.file.pathExtension, ext, viewer.exportStatus)
            if ext == "obj" {
                XCTAssertEqual(result.files.count, 3)
                let texture = try XCTUnwrap(AutoScaleViewModel.diffuseTexture(for: result.file))
                XCTAssertNotNil(NSImage(contentsOf: texture))
                viewer.export(format: ext)
                for _ in 0..<200 where viewer.exporting { try await Task.sleep(for: .milliseconds(50)) }
                XCTAssertFalse(viewer.exportStatus.isEmpty)
                XCTAssertEqual(viewer.lastExport, result)
            }
            try await load(result.file)
            try await load(source)
        }
        viewer.chooseExport = { _,_,_,_ in nil }
        viewer.export(format: "obj")
        for _ in 0..<100 where viewer.exporting { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(viewer.lastExport)
    }
}
