import SwiftUI
import UIKit
import AVFoundation

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 500
        cache.totalCostLimit = 150 * 1024 * 1024
    }

    func get(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ img: UIImage, for key: String) {
        cache.setObject(img, forKey: key as NSString)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

struct AuthImage: View {
    let url: URL?
    var videoFallbackURL: URL? = nil
    var contentMode: ContentMode = .fill
    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                ZStack {
                    Color(.secondarySystemBackground)
                    Image(systemName: videoFallbackURL != nil ? "video.fill" : "photo")
                        .foregroundStyle(.secondary)
                }
            } else {
                ZStack {
                    Color(.secondarySystemBackground)
                    ProgressView()
                        .scaleEffect(0.7)
                }
            }
        }
        .task(id: url) {
            await load()
        }
    }

    private func load() async {
        guard let url else {
            failed = true
            return
        }
        let key = url.absoluteString
        if let cached = ImageCache.shared.get(key) {
            self.uiImage = cached
            return
        }
        do {
            let (data, resp) = try await APIClient.shared.session.data(from: url)
            let mime = (resp as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
            if let http = resp as? HTTPURLResponse,
               http.statusCode == 200,
               !mime.contains("svg"),
               let img = UIImage(data: data) {
                ImageCache.shared.set(img, for: key)
                await MainActor.run {
                    self.uiImage = img
                    self.failed = false
                }
                return
            }
        } catch {}

        if let videoURL = videoFallbackURL {
            if let vImg = await generateVideoThumbnail(from: videoURL) {
                ImageCache.shared.set(vImg, for: key)
                await MainActor.run {
                    self.uiImage = vImg
                    self.failed = false
                }
                return
            }
        }

        await MainActor.run { self.failed = true }
    }

    private func generateVideoThumbnail(from videoURL: URL) async -> UIImage? {
        let headers = APIClient.shared.authHeaders(for: videoURL)
        let asset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let time = CMTime(seconds: 1.0, preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: time) { cgImage, _, _ in
                if let cgImage {
                    continuation.resume(returning: UIImage(cgImage: cgImage))
                } else {
                    generator.generateCGImageAsynchronously(for: .zero) { cgZero, _, _ in
                        if let cgZero {
                            continuation.resume(returning: UIImage(cgImage: cgZero))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
            }
        }
    }
}
