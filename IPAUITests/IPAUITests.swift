//
//  IPAUITests.swift
//  IPAUITests
//
//  Created by Brice Lebrun on 06/02/2025.
//

import XCTest

final class IPAUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testIndependentViewerAndMarkerTool() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertFalse(app.buttons["viewer.open"].exists)
        XCTAssertFalse(app.buttons["viewer.toggle"].exists)
        XCTAssertFalse(app.buttons["step.capture"].isEnabled)
        XCTAssertTrue(app.buttons["photos.openModel"].exists)
        XCTAssertFalse(app.buttons["step.scale"].exists)
        app.buttons["step.viewer"].click()
        XCTAssertTrue(app.buttons["viewer.open"].waitForExistence(timeout: 10))
        app.buttons["step.export"].click()
        XCTAssertTrue(app.buttons["export.open"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["viewer.export"].exists)
        XCTAssertFalse(app.buttons["viewer.toggle"].exists)
        XCTAssertFalse(app.buttons["viewer.open"].exists)
        app.buttons["step.tools"].click()
        XCTAssertFalse(app.buttons["viewer.open"].exists)
        XCTAssertFalse(app.buttons["viewer.toggle"].exists)
        let markerTool = app.buttons["tool.markers"]
        XCTAssertTrue(markerTool.waitForExistence(timeout: 5))
        markerTool.click()
        XCTAssertTrue(app.buttons["markers.export"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["viewer.open"].exists)
    }

    @MainActor
    func testModelExportAndDataverseSelection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("specimen.obj")
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".write(to: source, atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        app.buttons["photos.openModel"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(source.path)
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let qr = app.buttons["model.qr"]
        XCTAssertTrue(qr.waitForExistence(timeout: 10))
        qr.click()
        XCTAssertTrue(app.buttons["Select Texture"].waitForExistence(timeout: 5))
        app.buttons["By distance"].click()
        XCTAssertTrue(app.buttons["Add reference"].waitForExistence(timeout: 5))
        app.buttons["step.export"].click()
        let format = app.popUpButtons["export.format"]
        format.click()
        app.menuItems["GLB"].click()
        app.buttons["viewer.export"].click()
        app.buttons["Continue"].firstMatch.click()
        app.buttons["Save"].firstMatch.click()
        let deposit = app.buttons["export.dataverse"]
        XCTAssertTrue(deposit.waitForExistence(timeout: 10))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("specimen-edited.glb").path))
        deposit.click()
        XCTAssertTrue(app.staticTexts["specimen-edited.glb"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["specimen.obj"].exists)
        app.buttons["step.export"].click()
        XCTAssertEqual(format.value as? String, "GLB")
        app.buttons["viewer.export"].click()
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["specimen-edited.glb"].exists)
        app.buttons["step.viewer"].click()
        app.buttons["Set current view as front"].click()
        app.buttons["step.export"].click()
        XCTAssertTrue(app.staticTexts["Model edited since export"].waitForExistence(timeout: 5))
        app.buttons["step.viewer"].click()
        app.buttons["Undo edit"].click()
        app.buttons["step.export"].click()
        XCTAssertFalse(app.staticTexts["Model edited since export"].exists)
    }

    @MainActor
    func testPhotoSelectionControlsReconstruction() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pixel = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg=="))
        let file = folder.appendingPathComponent("sample.png")
        try pixel.write(to: file)

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-ApplePersistenceIgnoreState", "YES", "-review.exclude", "NO"]
        app.launch()
        let add = app.buttons["Add photos…"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(file.path)
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 5))
        let tile = app.descendants(matching: .any)["photo.sample.png"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.click()
        XCTAssertFalse(app.buttons["step.capture"].isEnabled)
        tile.click()
        app.buttons["step.capture"].click()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["viewer.open"].exists)
        XCTAssertFalse(app.buttons["Start"].isEnabled)
        XCTAssertFalse(app.buttons["Stop"].isEnabled)
    }

    @MainActor
    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }
}
