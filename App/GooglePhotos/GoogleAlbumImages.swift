import os
import UIKit

/// The album links and media URLs only live for the duration of the viewer.
final class GoogleAlbumImages: Sendable {
    static let shared = GoogleAlbumImages()
    private static let prefix = "google-photos:"
    private let entries = OSAllocatedUnfairLock(initialState: [String: SharedGoogleMedia]())

    static func contains(_ id: String) -> Bool { id.hasPrefix(prefix) }

    @MainActor func install(_ items: [SharedGoogleMedia]) -> [Asset] {
        let scope = Self.prefix + UUID().uuidString + ":"
        // HomeRoll displays wall-clock dates as UTC. Use the device's zone for Google timestamps.
        let zone = TimeZone.current
        let assets = items.map { item in
            let date = item.date.map { $0.addingTimeInterval(Double(zone.secondsFromGMT(for: $0))) } ?? .distantPast
            return Asset(id: scope + item.id, isImage: !item.isVideo, isFavorite: false, date: date,
                         ratio: item.ratio, durationMs: item.durationMs, livePhotoVideoId: nil, city: nil, country: nil)
        }
        entries.withLock { entries in
            for (asset, item) in zip(assets, items) { entries[asset.id] = item }
        }
        return assets
    }

    func remove(_ ids: [String]) {
        entries.withLock { entries in
            for id in ids {
                entries.removeValue(forKey: id)
                ImageCache.shared.evictGoogleMedia(id)
            }
        }
    }

    func videoURL(_ id: String) -> URL? { entries.withLock { $0[id]?.videoURL } }

    func load(_ id: String, size: ImmichClient.Size, key: String) async -> UIImage? {
        let dimension = size == .thumbnail ? 512 : 2048
        guard let url = entries.withLock({ $0[id]?.imageURL(maxDimension: dimension) }),
              let (bytes, response) = try? await SharedGoogleNetwork.media.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, SharedGoogleAlbum.mediaURLIsAllowed(finalURL),
              http.mimeType?.hasPrefix("image/") == true,
              !Task.isCancelled, let image = ImageCache.decode(bytes) else { return nil }
        return entries.withLock { entries in
            guard entries[id] != nil else { return nil }
            ImageCache.shared.set(key, image)
            return image
        }
    }
}
