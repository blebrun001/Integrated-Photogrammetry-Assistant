//  OBJScaler.swift
//  Scales the vertices of a .obj 3D model file using a given factor.

import Foundation

public class OBJScaler {
    public init() {}

    // Scales the given OBJ file based on uncalibrated and real-world values.
    // - Parameters:
    //   - file: The URL of the OBJ file to be scaled.
    //   - uncalibrated: The original (uncalibrated) size.
    //   - real: The target real-world size.
    //   - overwrite: Whether to overwrite the original file or create a new one.
    // - Returns: URL of the resulting scaled OBJ file.
    public func scaleOBJ(file: URL, uncalibrated: Double, real: Double, overwrite: Bool) throws -> URL {
        let scaleFactor = real / uncalibrated
        guard real.isFinite, real > 0 else { throw AutoScaleError.invalidRealWorldValue }
        guard uncalibrated > 0, scaleFactor.isFinite, scaleFactor > 0 else {
            throw AutoScaleError.invalidUncalibratedDistance
        }
        let input = try String(contentsOf: file, encoding: .utf8)
        var output = Data()
        output.reserveCapacity(input.utf8.count)
        var vertexCount = 0
        for line in input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.drop(while: \.isWhitespace)
            if trimmed.first == "v", trimmed.dropFirst().first?.isWhitespace == true {
                let fields = trimmed.split(maxSplits: 4, whereSeparator: \.isWhitespace)
                guard fields.count >= 4 else { throw CocoaError(.fileReadCorruptFile) }
                var vertex = "v"
                for field in fields[1...3] {
                    guard let value = Double(field), (value * scaleFactor).isFinite else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    vertex += " \(value * scaleFactor)"
                }
                if fields.count == 5 { vertex += " " + fields[4] }
                output.append(contentsOf: vertex.utf8)
                vertexCount += 1
            } else {
                output.append(contentsOf: line.utf8)
            }
            output.append(10)
        }
        guard vertexCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
        if overwrite {
            try output.write(to: file, options: .atomic)
            return file
        }
        let folder = file.deletingLastPathComponent()
        var destination = folder.appendingPathComponent("scaled_" + file.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("scaled_\(UUID().uuidString)_" + file.lastPathComponent)
        }
        try output.write(to: destination, options: .withoutOverwriting)
        return destination
    }
}
