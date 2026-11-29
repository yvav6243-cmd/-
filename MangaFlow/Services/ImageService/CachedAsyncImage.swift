import SwiftUI
import UIKit

struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL?
    let contentMode: ContentMode
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var didFail = false
    @State private var reloadToken = UUID()

    init(
        url: URL?,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.contentMode = contentMode
        self.placeholder = placeholder
        if let url, let cached = ImageCacheService.shared.cachedMemoryImage(for: url) {
            _loadedImage = State(initialValue: cached)
        }
    }

    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            } else if didFail {
                ZStack {
                    placeholder()
                    Button {
                        didFail = false
                        reloadToken = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                placeholder()
            }
        }
        .task(id: "\(url?.absoluteString ?? "nil")-\(reloadToken.uuidString)") {
            guard let url else {
                loadedImage = nil
                didFail = false
                return
            }
            if let mem = ImageCacheService.shared.cachedMemoryImage(for: url) {
                loadedImage = mem
                didFail = false
                return
            }
            loadedImage = nil
            didFail = false
            do {
                let image = try await ImageCacheService.shared.image(for: url)
                if !Task.isCancelled {
                    loadedImage = image
                }
            } catch {
                if !Task.isCancelled {
                    didFail = true
                }
            }
        }
    }
}

struct DefaultCoverPlaceholder: View {
    let title: String

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.secondary.opacity(0.18),
                    Color.secondary.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 6) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.7))
                Text(title)
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
            }
        }
    }
}
