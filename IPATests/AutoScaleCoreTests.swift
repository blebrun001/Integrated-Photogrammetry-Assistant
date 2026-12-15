import XCTest
@testable import IPA

final class AutoScaleCoreTests: XCTestCase {

    func testOBJMeshAnalyzerMeasuresDistanceInsideTextureRegion() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let objURL = tempDir.appendingPathComponent("mesh.obj")
        let obj = """
        v 0 0 0
        v 3 4 0
        vt 0.2 0.8
        vt 0.8 0.2
        f 1/1 2/2
        """
        try obj.write(to: objURL, atomically: true, encoding: .utf8)

        let analyzer = OBJMeshAnalyzer()
        let measurement = try analyzer.measureDistance(
            objURL: objURL,
            boundingBox: CGRect(x: 0, y: 0, width: 100, height: 100),
            textureSize: CGSize(width: 100, height: 100)
        )

        XCTAssertEqual(measurement.distance, 5.0, accuracy: 0.0001)
        let uv1 = try XCTUnwrap(measurement.uv1)
        let uv2 = try XCTUnwrap(measurement.uv2)
        XCTAssertEqual(uv1.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(uv2.y, 0.2, accuracy: 0.0001)
    }

    func testOBJMeshAnalyzerThrowsWhenRegionHasFewerThanTwoVertices() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let objURL = tempDir.appendingPathComponent("mesh.obj")
        let obj = """
        v 0 0 0
        v 1 0 0
        vt 0.2 0.8
        vt 0.8 0.2
        f 1/1 2/2
        """
        try obj.write(to: objURL, atomically: true, encoding: .utf8)

        let analyzer = OBJMeshAnalyzer()
        XCTAssertThrowsError(
            try analyzer.measureDistance(
                objURL: objURL,
                boundingBox: CGRect(x: 0, y: 0, width: 10, height: 10),
                textureSize: CGSize(width: 100, height: 100)
            )
        ) { error in
            XCTAssertEqual(error as? AutoScaleError, .noVerticesInRegion)
        }
    }

    func testScaleCopyAndReplacementPreserveAttributesAndRejectCorruptVertices() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("object.obj")
        let initial = "mtllib selected.mtl\r\n  v\t1 2 3 0.1 0.2 0.3\r\nvn 0 1 0\r\n"
        try initial.write(to: source, atomically: true, encoding: .utf8)
        let scaler = OBJScaler()
        let copy = try scaler.scaleOBJ(file: source, uncalibrated: 2, real: 4, overwrite: false)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), initial)
        let text = try String(contentsOf: copy, encoding: .utf8)
        XCTAssertTrue(text.contains("v 2.0 4.0 6.0 0.1 0.2 0.3"))
        XCTAssertTrue(text.contains("vn 0 1 0"))
        XCTAssertEqual(try scaler.scaleOBJ(file: source, uncalibrated: 2, real: 4, overwrite: true), source)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), text)
        XCTAssertThrowsError(try scaler.scaleOBJ(file: source, uncalibrated: 0, real: 2, overwrite: true))
        let invalid = "v 1 2 3\nv 4 NaN 6"
        try invalid.write(to: source, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try scaler.scaleOBJ(file: source, uncalibrated: 1, real: 2, overwrite: true))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), invalid)
        try "map_Kd wrong.png".write(to: folder.appendingPathComponent("other.mtl"), atomically: true, encoding: .utf8)
        try Data().write(to: folder.appendingPathComponent("wrong.png"))
        XCTAssertNil(AutoScaleViewModel.diffuseTexture(for: copy))
        let texture = folder.appendingPathComponent("correct texture.png")
        try Data().write(to: texture)
        try "map_Kd correct texture.png".write(to: folder.appendingPathComponent("selected.mtl"), atomically: true, encoding: .utf8)
        XCTAssertEqual(AutoScaleViewModel.diffuseTexture(for: copy), texture.resolvingSymlinksInPath())
    }

    func testAmbiguousAndInvalidSurfaceCoordinates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: url) }
        let base = "v\t0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf -3/-3 -2/-2 -1/-1 # triangle\n"
        let mesh = OBJMeshAnalyzer()
        func distance(_ text: String) throws -> Double {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return try mesh.measureDistance(objURL: url, boundingBox: .zero, textureSize: CGSize(width: 10, height: 10),
                corners: [CGPoint(x: 1,y: 1),CGPoint(x: 2,y: 1),CGPoint(x: 2,y: 2),CGPoint(x: 1,y: 2)]).distance
        }
        XCTAssertEqual(try distance(base), sqrt(2)/10, accuracy: 1e-10)
        XCTAssertThrowsError(try distance(base + "v 0 0 1\nf 4/1 2/2 3/3")) {
            XCTAssertEqual($0 as? AutoScaleError, .ambiguousUV)
        }
        XCTAssertThrowsError(try distance(base + "f 1/1 2/2 42/3"))
        XCTAssertThrowsError(try distance("v nan 0 0\n" + base))
    }
}
