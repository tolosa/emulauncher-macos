import SwiftUI
import ImageIO

struct ArtRequest: Hashable, Sendable {
    let bases: [URL]
    let pixels: Int
    var hasExtension = false

    static func game(_ game: Game, media: URL, kinds: [String], pixels: Int) -> Self {
        let system = media.appendingPathComponent(game.id.system, isDirectory: true)
        return Self(bases: kinds.map { system.appendingPathComponent($0).appendingPathComponent(game.mediaPath) }, pixels: pixels)
    }
    static func platform(_ url: URL, pixels: Int = 72) -> Self { Self(bases: [url], pixels: pixels, hasExtension: true) }
}

private actor ThumbnailCache {
    private static let workers = (0..<3).map { _ in ThumbnailCache() }
    private let cache = NSCache<NSString, Entry>()
    private final class Entry { let image: CGImage?; init(_ image: CGImage?) { self.image = image } }

    init() { cache.totalCostLimit = 48 * 1024 * 1024; cache.countLimit = 800 }

    static func load(_ request: ArtRequest) async -> CGImage? {
        // Route identical requests to the same worker while unrelated artwork decodes in parallel.
        let index = Int(request.hashValue.magnitude % UInt(workers.count))
        return await workers[index].image(request)
    }

    static func clearAll() async {
        for worker in workers { await worker.clear() }
    }

    private func image(_ request: ArtRequest) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = (String(request.pixels) + "\n" + request.bases.map(\.path).joined(separator: "\n")) as NSString
        if let cached = cache.object(forKey: key) { return cached.image }
        for base in request.bases {
            let urls = request.hasExtension ? [base] : ["png", "jpg", "jpeg", "webp"].map { base.appendingPathExtension($0) }
            for file in urls {
                guard !Task.isCancelled else { return nil }
                guard FileManager.default.fileExists(atPath: file.path),
                      let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: request.pixels
                      ] as CFDictionary) else { continue }
                cache.setObject(Entry(image), forKey: key, cost: image.bytesPerRow * image.height)
                return image
            }
        }
        if !Task.isCancelled { cache.setObject(Entry(nil), forKey: key) }
        return nil
    }

    private func clear() { cache.removeAllObjects() }
}

struct ArtworkImage<Content: View>: View {
    let request: ArtRequest
    @ViewBuilder var content: (Image?) -> Content
    @State private var image: CGImage?

    var body: some View {
        // Keep the loading task attached even when the caller has no placeholder view.
        ZStack {
            content(image.map { Image(decorative: $0, scale: 1).resizable() })
        }
        .onDisappear { image = nil }
        .task(id: request) {
            image = nil
            let loaded = await ThumbnailCache.load(request)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct Artwork: View {
    let request: ArtRequest
    var mode: ContentMode = .fit
    var fallback: String? = "gamecontroller"
    var fallbackSize: CGFloat?
    static func clearCache() async { await ThumbnailCache.clearAll() }

    var body: some View {
        ArtworkImage(request: request) { image in
            if let image {
                image.aspectRatio(contentMode: mode)
            } else if let fallback {
                Image(systemName: fallback)
                    .font(.system(size: fallbackSize ?? (request.hasExtension ? 13 : 30), weight: .light))
                    .foregroundStyle(.secondary.opacity(0.6))
            }
        }
    }
}

