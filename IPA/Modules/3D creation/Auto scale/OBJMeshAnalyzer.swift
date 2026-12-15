//  OBJMeshAnalyzer.swift
//  OBJ parsing and UV-region distance measurement for Auto Scale.

import Foundation
import CoreGraphics
import simd

final class OBJMeshAnalyzer {
    struct Candidate {
        let vertex: SIMD3<Double>
        let uv: SIMD2<Double>
    }

    func measureDistance(objURL: URL, boundingBox: CGRect, textureSize: CGSize, corners: [CGPoint] = []) throws -> AutoScaleMeasurement {
        let mesh = try parseMesh(at: objURL)

        let width = Double(textureSize.width)
        let height = Double(textureSize.height)

        guard width > 0, height > 0 else { throw AutoScaleError.noVerticesInRegion }
        if corners.count == 4 {
            let uv = corners.map { SIMD2<Double>($0.x / width, $0.y / height) }
            let points = try surfacePoints(at: uv, in: mesh)
            guard points.count == 4 else { throw AutoScaleError.noVerticesInRegion }
            let diagonal = ((points[0] - points[2]).length + (points[1] - points[3]).length) / 2
            guard diagonal.isFinite, diagonal > 0 else { throw AutoScaleError.invalidUncalibratedDistance }
            return AutoScaleMeasurement(distance: diagonal, uv1: uv[0], uv2: uv[2])
        }
        let uMin = Double(boundingBox.minX) / width
        let uMax = Double(boundingBox.maxX) / width
        let vMin = Double(boundingBox.minY) / height
        let vMax = Double(boundingBox.maxY) / height

        let candidates = collectCandidates(mesh: mesh, uMin: uMin, uMax: uMax, vMin: vMin, vMax: vMax)
        guard candidates.count >= 2 else {
            throw AutoScaleError.noVerticesInRegion
        }

        var maxDistance: Double = 0
        var bestPair: (SIMD2<Double>, SIMD2<Double>)?

        for i in 0..<(candidates.count - 1) {
            for j in (i + 1)..<candidates.count {
                let v1 = candidates[i].vertex
                let v2 = candidates[j].vertex
                let distance = (v1 - v2).length
                if distance > maxDistance {
                    maxDistance = distance
                    bestPair = (candidates[i].uv, candidates[j].uv)
                }
            }
        }

        return AutoScaleMeasurement(distance: maxDistance, uv1: bestPair?.0, uv2: bestPair?.1)
    }

    // Locate each detected marker corner inside a UV triangle, even on a coarse mesh.
    private func surfacePoints(at corners: [SIMD2<Double>], in mesh: OBJMesh) throws -> [SIMD3<Double>] {
        func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.y - a.y * b.x }
        var hits = [SIMD3<Double>?](repeating: nil, count: corners.count)
        // Visit each triangle once. A shared edge is valid, but stacked UV islands can
        // map one printed corner to different surfaces and give a plausible false scale.
        for face in mesh.faces where face.vertexIndices.count >= 3 {
            guard let first = face.textureIndices[0] else { continue }
            let origin = mesh.texcoords[first]
            let a = mesh.vertices[face.vertexIndices[0]]
            for i in 1..<(face.vertexIndices.count - 1) {
                guard let second = face.textureIndices[i], let third = face.textureIndices[i+1] else { continue }
                let u = mesh.texcoords[second] - origin, v = mesh.texcoords[third] - origin
                let determinant = cross(u,v)
                guard abs(determinant) > 1e-15 else { continue }
                for index in corners.indices {
                    let delta = corners[index] - origin
                    let b = cross(delta,v) / determinant, c = cross(u,delta) / determinant
                    guard b >= -1e-9, c >= -1e-9, b+c <= 1.000000001 else { continue }
                    let e1 = mesh.vertices[face.vertexIndices[i]] - a
                    let e2 = mesh.vertices[face.vertexIndices[i+1]] - a
                    let position = a + e1*b + e2*c
                    if let previous = hits[index],
                       (position-previous).length > max(e1.length,e2.length) * 1e-7 + 1e-12 {
                        throw AutoScaleError.ambiguousUV
                    }
                    hits[index] = position
                }
            }
        }
        return hits.compactMap { $0 }
    }

    func parseMesh(at url: URL) throws -> OBJMesh {
        let content = try String(contentsOf: url, encoding: .utf8)
        var vertices: [SIMD3<Double>] = []
        var texcoords: [SIMD2<Double>] = []
        var faces: [OBJFace] = []

        func resolve(_ token: Substring, count: Int) throws -> Int {
            guard let value = Int(token), value != 0 else { throw CocoaError(.fileReadCorruptFile) }
            let index = value < 0 ? count + value : value - 1
            guard index >= 0 && index < count else { throw CocoaError(.fileReadCorruptFile) }
            return index
        }
        // Never skip an invalid vertex, which would shift all following face indices.
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.prefix { $0 != "#" }
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let key = fields.first else { continue }
            switch key {
            case "v":
                guard fields.count >= 4, let x = Double(fields[1]), let y = Double(fields[2]),
                      let z = Double(fields[3]), x.isFinite, y.isFinite, z.isFinite else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                vertices.append(SIMD3(x,y,z))
            case "vt":
                guard fields.count >= 2, let u = Double(fields[1]),
                      let v = fields.count >= 3 ? Double(fields[2]) : 0, u.isFinite, v.isFinite else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                texcoords.append(SIMD2(u,v))
            case "f":
                var vertexIndices: [Int] = []
                var textureIndices: [Int?] = []
                for token in fields.dropFirst() {
                    let parts = token.split(separator: "/", omittingEmptySubsequences: false)
                    guard let vertex = parts.first else { throw CocoaError(.fileReadCorruptFile) }
                    vertexIndices.append(try resolve(vertex, count: vertices.count))
                    let texture = parts.count > 1 && !parts[1].isEmpty ? try resolve(parts[1], count: texcoords.count) : nil
                    textureIndices.append(texture)
                }
                faces.append(OBJFace(vertexIndices: vertexIndices, textureIndices: textureIndices))
            default: continue
            }
        }

        return OBJMesh(vertices: vertices, texcoords: texcoords, faces: faces)
    }

    private func collectCandidates(mesh: OBJMesh, uMin: Double, uMax: Double, vMin: Double, vMax: Double) -> [Candidate] {
        var candidates: [Candidate] = []
        var seen = Set<Int>()
        for face in mesh.faces {
            for (vertexIndex, texIndex) in zip(face.vertexIndices, face.textureIndices) {
                guard let texIndex else { continue }
                guard mesh.vertices.indices.contains(vertexIndex), mesh.texcoords.indices.contains(texIndex) else { continue }
                let uv = mesh.texcoords[texIndex]
                if uv.x >= uMin && uv.x <= uMax && uv.y >= vMin && uv.y <= vMax, seen.insert(vertexIndex).inserted {
                    let vertex = mesh.vertices[vertexIndex]
                    candidates.append(Candidate(vertex: vertex, uv: uv))
                }
            }
        }
        return candidates
    }
}

struct OBJMesh {
    let vertices: [SIMD3<Double>]
    let texcoords: [SIMD2<Double>]
    let faces: [OBJFace]
}

struct OBJFace {
    let vertexIndices: [Int]
    let textureIndices: [Int?]
}
