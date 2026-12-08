import SwiftUI
import UIKit

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func get(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ img: UIImage, for key: String) {
        cache.setObject(img, forKey: key as NSString)
    }
}

struct AuthImage: View {
    let url: URL?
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
                    Image(systemName: "photo")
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
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let img = UIImage(data: data) {
                ImageCache.shared.set(img, for: key)
                await MainActor.run {
                    self.uiImage = img
                    self.failed = false
                }
            } else {
                await MainActor.run { self.failed = true }
            }
        } catch {
            await MainActor.run { self.failed = true }
        }
    }
}
