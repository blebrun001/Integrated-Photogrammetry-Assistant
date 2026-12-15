//  BarcodeDetector.swift
//  Vision-backed Micro QR detection for Auto Scale.

import Foundation
import CoreGraphics
import Vision
import simd

final class BarcodeDetector {
    struct DetectionOptions {
        let useTiling: Bool
        let tileDimension: Int
        let overlap: Int
        let deduplicationTolerance: CGFloat
        var secondScale = false

        static func recommended(for image: CGImage, mode: AutoScaleViewModel.DetectionMode) -> DetectionOptions {
            let longestSide = max(image.width, image.height)

            switch mode {
            case .singlePass:
                return DetectionOptions(useTiling: false,
                                        tileDimension: longestSide,
                                        overlap: 0,
                                        deduplicationTolerance: 24)
            case .tiled:
                let tileDimension = suggestedTileSize(for: longestSide)
                let overlap = max(64, tileDimension / 5)
                return DetectionOptions(useTiling: true,
                                        tileDimension: tileDimension,
                                        overlap: overlap,
                                        deduplicationTolerance: 32, secondScale: true)
            case .automatic:
                let enableTiling = longestSide > 2048
                if enableTiling {
                    let tileDimension = suggestedTileSize(for: longestSide)
                    let overlap = max(64, tileDimension / 5)
                    return DetectionOptions(useTiling: true,
                                            tileDimension: tileDimension,
                                            overlap: overlap,
                                            deduplicationTolerance: 32)
                } else {
                    return DetectionOptions(useTiling: false,
                                            tileDimension: longestSide,
                                            overlap: 0,
                                            deduplicationTolerance: 24)
                }
            }
        }

        private static func suggestedTileSize(for longestSide: Int) -> Int {
            if longestSide >= 8192 {
                return 1536
            } else if longestSide >= 4096 {
                return 1024
            } else {
                return 768
            }
        }
    }

    struct DetectionOutcome {
        let regions: [OCRTextRegion]
        let tilesScanned: Int
        let options: DetectionOptions
    }

    func detectBarcodes(
        in cgImage: CGImage,
        symbologies: [VNBarcodeSymbology],
        options: DetectionOptions
    ) throws -> DetectionOutcome {
        guard !symbologies.isEmpty else {
            return DetectionOutcome(regions: [], tilesScanned: 0, options: options)
        }

        if !options.useTiling {
            let regions = try detect(on: cgImage, symbologies: symbologies, offset: .zero)
            return DetectionOutcome(regions: refine(regions, in: cgImage), tilesScanned: 1, options: options)
        }

        let tileSize = max(1, options.tileDimension)
        let width = cgImage.width
        let height = cgImage.height

        var aggregated: [OCRTextRegion] = []
        var tileCount = 0

        func scanTiles(size tileSize: Int, overlap: Int) throws {
            let stride = max(1, tileSize - max(0, overlap))
            // Distribute overlap evenly and align the last tile with the texture edge.
            // This avoids tiny trailing crops and unnecessary Vision requests.
            func origins(_ length: Int) -> [Int] {
                let span = max(0, length-tileSize)
                if span == 0 { return [0] }
                let intervals = (span+stride-1)/stride
                return (0...intervals).map { $0*span/intervals }
            }
            let columns = origins(width)
            let tileWidth = min(tileSize, width)
            let tileHeight = min(tileSize, height)
            for y in origins(height) {
                for x in columns {
                    let tileRect = CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
                    // CGImage crops from the top left. Vision and OBJ UVs use the bottom left.
                    if let tileImage = cgImage.cropping(to: tileRect) {
                        let offset = CGPoint(x: CGFloat(x), y: CGFloat(height - y - tileHeight))
                        let regions = try detect(on: tileImage, symbologies: symbologies, offset: offset)
                        aggregated.append(contentsOf: regions)
                        tileCount += 1
                    }
                }
            }
        }

        try scanTiles(size: tileSize, overlap: options.overlap)
        // Explicit Tiling prioritises recall. Auto retries only when the first grid found nothing.
        if (options.secondScale || aggregated.isEmpty) && max(width,height) > tileSize {
            let other = tileSize == 768 ? 1024 : 768
            try scanTiles(size: other, overlap: other/3)
        }

        // Whole-frame detection also sees symbols cut by a tile boundary.
        // Bound its cost on very large textures.
        if max(width,height) > tileSize && (max(width,height) <= 4096 || aggregated.isEmpty) {
            if let overview = try? detect(on: cgImage, symbologies: symbologies, offset: .zero) {
                aggregated.append(contentsOf: overview)
            }
        }
        let deduplicated = deduplicate(aggregated, tolerance: options.deduplicationTolerance)
        return DetectionOutcome(regions: refine(deduplicated, in: cgImage),
                                tilesScanned: max(tileCount, 1),
                                options: options)
    }

    private func refine(_ regions: [OCRTextRegion], in image: CGImage) -> [OCRTextRegion] {
        // Use the full texture after deduplication. Tile boundaries may cut the white margin.
        regions.map { region in
            var result = region
            if let corners = MarkerEdges.refine(region.corners, in: image) {
                result.corners = corners
            }
            return result
        }
    }

    private func detect(on cgImage: CGImage, symbologies: [VNBarcodeSymbology], offset: CGPoint) throws -> [OCRTextRegion] {
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        var regions: [OCRTextRegion] = []

        let request = VNDetectBarcodesRequest { request, error in
            guard error == nil,
                  let observations = request.results as? [VNBarcodeObservation] else { return }

            for observation in observations where observation.confidence > 0 {
                guard symbologies.contains(observation.symbology) else { continue }
                let localRect = VNImageRectForNormalizedRect(observation.boundingBox,
                                                             Int(imageSize.width),
                                                             Int(imageSize.height)).integral
                    .clamped(to: CGRect(origin: .zero, size: imageSize))
                guard localRect.width > 0, localRect.height > 0 else { continue }

                let payload = observation.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Micro QR"
                let globalRect = localRect.offsetBy(dx: offset.x, dy: offset.y)

                let observed = [observation.topLeft, observation.topRight, observation.bottomRight, observation.bottomLeft].map {
                    CGPoint(x: $0.x * imageSize.width, y: $0.y * imageSize.height)
                }

                regions.append(
                    OCRTextRegion(
                        text: payload.isEmpty ? "Micro QR" : payload,
                        confidence: observation.confidence,
                        boundingBox: globalRect,
                        corners: observed.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) },
                        area: Double(globalRect.width * globalRect.height)
                    )
                )
            }
        }

        request.symbologies = symbologies
        request.revision = VNDetectBarcodesRequest.currentRevision

        do {
            try autoreleasepool {
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
                try handler.perform([request])
            }
        } catch {
            throw AutoScaleError.ocrFailed
        }

        return regions
    }

    private func deduplicate(_ regions: [OCRTextRegion], tolerance: CGFloat) -> [OCRTextRegion] {
        guard regions.count > 1, tolerance > 0 else { return regions }

        var filtered: [OCRTextRegion] = []

        for region in regions {
            let center = CGPoint(x: region.boundingBox.midX, y: region.boundingBox.midY)
            if let existingIndex = filtered.firstIndex(where: { center.distance(to: CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY)) <= tolerance }) {
                let existing = filtered[existingIndex]
                let shouldReplace = region.confidence > existing.confidence ||
                    (abs(region.confidence - existing.confidence) < 0.01 && region.area > existing.area)
                if shouldReplace {
                    filtered[existingIndex] = region
                }
            } else {
                filtered.append(region)
            }
        }

        return filtered
    }
}

// Vision sometimes places corners inside the finder pattern. Fit the outer ink
// transitions independently, preserving perspective. Keep the original estimate
// if any edge lacks contrast, is clipped, or disagrees with the initial region.
enum MarkerEdges {
    private typealias V = SIMD2<Double>
    private struct Line {
        let start: V
        let delta: V
        func intersection(_ other: Line) -> V? {
            func cross(_ a: V, _ b: V) -> Double { a.x*b.y - a.y*b.x }
            let divisor = cross(delta, other.delta)
            guard abs(divisor) > 1e-8 else { return nil }
            return start + delta * (cross(other.start-start, other.delta)/divisor)
        }
    }

    static func refine(_ points: [CGPoint], in image: CGImage) -> [CGPoint]? {
        guard points.count == 4 else { return nil }
        let height = Double(image.height)
        let corners = points.map { V($0.x, height-$0.y) }
        let size = (0..<4).map { simd_length(corners[$0]-corners[($0+1)%4]) }.min() ?? 0
        guard size >= 24 else { return nil }
        let margin = size*0.15
        let region = corners.reduce(CGRect.null) { box,p in
            box.union(CGRect(x:p.x-margin, y:p.y-margin, width:2*margin, height:2*margin))
        }.integral.intersection(CGRect(x:0,y:0,width:image.width,height:image.height))
        guard let crop = image.cropping(to: region) else { return nil }
        let w = crop.width, h = crop.height
        guard w < 4096, h < 4096 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w*h)
        let ok = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.draw(crop, in: CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        guard ok else { return nil }
        let center = corners.reduce(V.zero,+) / 4
        func light(_ p: V) -> Double? {
            let x = Int(floor(p.x-region.minX)), y = Int(floor(p.y-region.minY))
            guard x >= 0, x < w, y >= 0, y < h else { return nil }
            return Double(pixels[y*w+x])
        }
        var lines: [Line] = []
        let radius = Int(ceil(size*0.115))
        for i in 0..<4 {
            let start = corners[i], edge = corners[(i+1)%4]-start
            var normal = simd_normalize(V(-edge.y,edge.x))
            if simd_dot(center-start, normal) < 0 { normal = -normal }
            var samples: [V] = []
            for j in 1..<64 {
                let t = Double(j)/64
                let base = start + t*edge
                guard let white = light(base-normal*Double(radius)) else { continue }
                let threshold = min(170,white*0.62)
                guard white-threshold > 40 else { continue }
                for k in (-radius+1)...radius {
                    guard let intensity = light(base+normal*Double(k)), intensity < threshold else { continue }
                    samples.append(V(t, Double(k)-0.5))
                    break
                }
            }
            guard let fit = robustFit(samples, tolerance: max(1.0,size*0.008)) else { return nil }
            lines.append(Line(start:start+normal*fit.x, delta:edge+normal*fit.y))
        }
        var result: [CGPoint] = []
        for i in 0..<4 {
            guard let point = lines[(i+3)%4].intersection(lines[i]),
                  simd_length(point-corners[i]) < 0.13*size else { return nil }
            result.append(CGPoint(x:point.x, y:height-point.y))
        }
        return result
    }

    // Some modules along a QR border are white. Only fit transitions supported
    // across most of the edge, so interior modules cannot pull the line inward.
    private static func robustFit(_ samples: [V], tolerance: Double) -> V? {
        guard samples.count >= 16 else { return nil }
        var best = V.zero, support = 0
        for a in samples where a.x < 0.4 {
            for b in samples where b.x-a.x > 0.55 {
                let slope = (b.y-a.y)/(b.x-a.x)
                let intercept = a.y-slope*a.x
                var count = 0
                for p in samples where abs(p.y-intercept-p.x*slope) <= tolerance { count += 1 }
                if count > support { support = count; best = V(intercept,slope) }
            }
        }
        guard support >= 16 else { return nil }
        let inliers = samples.filter { abs($0.y-best.x-best.y*$0.x) <= tolerance }
        let mean = inliers.reduce(V.zero,+) / Double(inliers.count)
        var xy = 0.0, xx = 0.0
        for p in inliers {
            let offset = p-mean
            xy += offset.x*offset.y
            xx += offset.x*offset.x
        }
        guard xx > 0 else { return nil }
        return V(mean.y-mean.x*xy/xx,xy/xx)
    }
}
