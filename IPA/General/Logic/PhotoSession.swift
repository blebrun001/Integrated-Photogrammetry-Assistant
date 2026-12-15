import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct PhotoItem: Identifiable {
    let id: URL
    var selected = true
    var manualSelection = false
    var preview: NSImage?
    var scores: PhotoScores?
    var unreadable: Bool { defects.contains("Unreadable") }
    var defects: [String] = []
}

@MainActor
final class PhotoSession: ObservableObject {
    @Published var photos: [PhotoItem] = []
    @Published var status = ""
    @Published var blur = UserDefaults.standard.object(forKey: "review.blur") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(blur, forKey: "review.blur") }
    }
    @Published var highlights = UserDefaults.standard.object(forKey: "review.highlights") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(highlights, forKey: "review.highlights") }
    }
    @Published var shadows = UserDefaults.standard.object(forKey: "review.shadows") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(shadows, forKey: "review.shadows") }
    }
    @Published var exclude = UserDefaults.standard.object(forKey: "review.exclude") as? Bool ?? false {
        didSet { UserDefaults.standard.set(exclude, forKey: "review.exclude") }
    }
    @Published private(set) var isAnalyzing = false
    @Published private(set) var progress = 0.0
    private var remaining = Set<URL>()
    private var generation = UUID()
    private var history: [[(Int, Bool, Bool)]] = []
    @Published private(set) var canUndoSelection = false

    func clear() {
        generation = UUID()
        analysis?.cancel()
        remaining.removeAll()
        history.removeAll()
        canUndoSelection = false
        photos = []
        isAnalyzing = false
        progress = 0
        status = ""
    }
    private var analysis: Task<Void, Never>?
    var selected: [URL] { photos.filter { $0.selected && !$0.unreadable }.map(\.id) }

    @Published private(set) var imports = 0

    func add(_ urls: [URL]) async {
        let token = generation
        imports += 1
        defer { imports -= 1 }
        let candidates = await Task.detached(priority: .userInitiated) { Self.discover(urls) }.value
        guard generation == token else { return }
        var known = Set(photos.map(\.id))
        let added = candidates.filter { known.insert($0).inserted }
        guard !added.isEmpty else { status = String(localized: "No new photos found."); return }
        photos += added.map { PhotoItem(id: $0) }
        remaining.formUnion(added)
        analyze(onlyPending: true)
    }

    nonisolated private static func discover(_ urls: [URL]) -> [URL] {
        var added: [URL] = []
        for url in urls {
            let directory = url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let files = directory
                ? ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? [])
                : [url]
            for file in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let path = file.standardizedFileURL
                if UTType(filenameExtension: path.pathExtension)?.conforms(to: .image) == true, !path.hasDirectoryPath {
                    added.append(path)
                }
            }
        }
        return added
    }

    func undoSelection() {
        guard let last = history.popLast() else { return }
        var items = photos
        for (index, selected, manual) in last {
            items[index].manualSelection = manual
            items[index].selected = !items[index].unreadable && (manual ? selected : (!exclude || items[index].defects.isEmpty))
        }
        photos = items
        canUndoSelection = !history.isEmpty
    }

    // nil returns the chosen images to the automatic rule.
    func select(_ indices: [Int], enabled: Bool?) {
        var before: [(Int, Bool, Bool)] = []
        var items = photos
        for index in indices where !items[index].unreadable {
            let selected = enabled ?? (!exclude || items[index].defects.isEmpty)
            let manual = enabled != nil
            guard items[index].selected != selected || items[index].manualSelection != manual else { continue }
            before.append((index, items[index].selected, items[index].manualSelection))
            items[index].selected = selected
            items[index].manualSelection = manual
        }
        guard !before.isEmpty else { return }
        history.append(before)
        if history.count > 30 { history.removeFirst() }
        canUndoSelection = true
        photos = items
    }

    func applyExclusion() {
        var items = photos
        for index in items.indices {
            if let scores = items[index].scores {
                items[index].defects = scores.flags(blur, highlights, shadows)
            }
            guard !items[index].manualSelection else { continue }
            items[index].selected = !items[index].unreadable && (!exclude || items[index].defects.isEmpty)
        }
        photos = items
    }

    func analyze(onlyPending: Bool = false) {
        analysis?.cancel()
        if !onlyPending { remaining = Set(photos.map(\.id)) }
        let pending = photos.indices.filter { remaining.contains(photos[$0].id) }
        isAnalyzing = true
        progress = 0
        analysis = Task {
            // Bound simultaneous image decodes and publish a single grid update per batch.
            for start in stride(from: 0, to: pending.count, by: 4) {
                guard !Task.isCancelled else { return }
                let end = min(start + 4, pending.count)
                status = String(localized: "Analyzing \(end) / \(pending.count)")
                await withTaskGroup(of: (Int, CGImage?, PhotoScores?).self) { group in
                    for index in pending[start..<end] {
                        let url = photos[index].id
                        group.addTask(priority: .utility) {
                            let result = PhotoQuality.evaluate(url)
                            return (index, result.0, result.1)
                        }
                    }
                    var results: [(Int, CGImage?, PhotoScores?)] = []
                    for await result in group { results.append(result) }
                    guard !Task.isCancelled else { return }
                    var items = photos
                    for (index, image, scores) in results {
                        remaining.remove(items[index].id)
                        items[index].preview = image.map { NSImage(cgImage: $0, size: .zero) }
                        items[index].scores = scores
                        let defects = scores?.flags(blur, highlights, shadows) ?? ["Unreadable"]
                        items[index].defects = defects
                        if image == nil { items[index].selected = false }
                        else if !items[index].manualSelection { items[index].selected = !exclude || defects.isEmpty }
                    }
                    photos = items
                    progress = Double(end) / Double(pending.count)
                }
            }
            guard !Task.isCancelled else { return }
            isAnalyzing = false
            status = String(localized: "Analysis complete.")
        }
    }
}

struct PhotoScores: Sendable {
    let energy: Double
    let light: Double
    let dark: Double

    func flags(_ blur: Double, _ highlights: Double, _ shadows: Double) -> [String] {
        var result: [String] = []
        if energy < 200 * (1-blur) { result.append("Blur") }
        if light > highlights { result.append("Highlights") }
        if dark > shadows { result.append("Shadows") }
        return result
    }
}

enum PhotoQuality {
    static func evaluate(_ url: URL) -> (CGImage?, PhotoScores?) {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return (nil, nil) }
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var energy = 0.0, light = 0, dark = 0
        for i in pixels.indices {
            let p = Int(pixels[i])
            if p >= 250 { light += 1 }
            if p <= 5 { dark += 1 }
            if i >= w && i < pixels.count-w && i % w > 0 && i % w < w-1 {
                let laplacian = 4*p - Int(pixels[i-1]) - Int(pixels[i+1]) - Int(pixels[i-w]) - Int(pixels[i+w])
                energy += Double(laplacian * laplacian)
            }
        }
        let count = Double(pixels.count)
        return (image, PhotoScores(energy: energy/count, light: Double(light)/count, dark: Double(dark)/count))
    }
}
