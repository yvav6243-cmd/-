import SwiftUI
import UIKit

struct ZoomablePageView: View {
    let page: ChapterPage
    let fitMode: ReaderFitMode
    let foregroundColor: Color
    let isPagedMode: Bool
    var onSingleTapLocation: ((CGPoint, CGSize) -> Void)? = nil

    @State private var loadedImage: UIImage? = nil
    @State private var isLoading = true
    @State private var errorMessage: String? = nil
    @State private var reloadToken = UUID()

    @State private var scale: CGFloat = 1.0
    @State private var baseScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    init(
        page: ChapterPage,
        fitMode: ReaderFitMode,
        foregroundColor: Color,
        isPagedMode: Bool,
        onSingleTapLocation: ((CGPoint, CGSize) -> Void)? = nil
    ) {
        self.page = page
        self.fitMode = fitMode
        self.foregroundColor = foregroundColor
        self.isPagedMode = isPagedMode
        self.onSingleTapLocation = onSingleTapLocation
        if let url = page.localFileURL ?? page.remoteURL,
           let cached = ImageCacheService.shared.cachedMemoryImage(for: url) {
            _loadedImage = State(initialValue: cached)
            _isLoading = State(initialValue: false)
        }
    }

    private var effectiveURL: URL? {
        page.localFileURL ?? page.remoteURL
    }

    var body: some View {
        GeometryReader { proxy in
            let containerSize = proxy.size

            ZStack {
                if let image = loadedImage {
                    pageImageView(image: image, containerSize: containerSize)
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        Text("Не удалось загрузить стр. \(page.index + 1)")
                            .font(.mfSubtitle)
                            .foregroundStyle(foregroundColor)
                        Text(errorMessage)
                            .font(.mfCaption)
                            .foregroundStyle(foregroundColor.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button {
                            reloadToken = UUID()
                        } label: {
                            Label("Повторить", systemImage: "arrow.clockwise")
                                .font(.mfCaption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.accentColor, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: containerSize.width, height: max(320, containerSize.height))
                } else if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(foregroundColor)
                        Text("Стр. \(page.index + 1)")
                            .font(.mfMicro)
                            .foregroundStyle(foregroundColor.opacity(0.6))
                    }
                    .frame(width: containerSize.width, height: max(360, containerSize.height))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    if scale > 1.05 {
                        scale = 1.0
                        baseScale = 1.0
                        offset = .zero
                        baseOffset = .zero
                    } else {
                        scale = 2.4
                        baseScale = 2.4
                    }
                }
            }
            .simultaneousGesture(
                SpatialTapGesture(count: 1)
                    .onEnded { event in
                        onSingleTapLocation?(event.location, containerSize)
                    }
            )
            .simultaneousGesture(magnificationGesture)
            .modifier(ConditionalPanGestureModifier(
                isEnabled: scale > 1.02,
                scale: scale,
                containerSize: containerSize,
                offset: $offset,
                baseOffset: $baseOffset
            ))
        }
        .frame(minHeight: isPagedMode ? nil : estimatedVerticalHeight)
        .task(id: "\(effectiveURL?.absoluteString ?? "nil")-\(reloadToken.uuidString)") {
            await fetchPageImage()
        }
    }

    private var estimatedVerticalHeight: CGFloat? {
        guard !isPagedMode else { return nil }
        if let image = loadedImage, image.size.width > 0 {
            let screenWidth = UIScreen.main.bounds.width
            return screenWidth * (image.size.height / image.size.width)
        }
        return 520
    }

    @ViewBuilder
    private func pageImageView(image: UIImage, containerSize: CGSize) -> some View {
        let aspect = image.size.width / max(1, image.size.height)

        Group {
            if !isPagedMode {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(width: containerSize.width)
            } else {
                switch fitMode {
                case .fitScreen:
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(aspect, contentMode: .fit)
                        .frame(width: containerSize.width, height: containerSize.height)
                case .fitWidth:
                    ScrollView(.vertical, showsIndicators: false) {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(aspect, contentMode: .fit)
                            .frame(width: containerSize.width)
                            .frame(minHeight: containerSize.height)
                    }
                case .fitHeight:
                    ScrollView(.horizontal, showsIndicators: false) {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(aspect, contentMode: .fit)
                            .frame(height: containerSize.height)
                            .frame(minWidth: containerSize.width)
                    }
                }
            }
        }
        .scaleEffect(scale)
        .offset(offset)
    }

    private var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let proposed = baseScale * value.magnification
                scale = min(max(1.0, proposed), 4.0)
            }
            .onEnded { _ in
                if scale <= 1.02 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        scale = 1.0
                        baseScale = 1.0
                        offset = .zero
                        baseOffset = .zero
                    }
                } else {
                    baseScale = scale
                }
            }
    }

    private func fetchPageImage() async {
        guard let url = effectiveURL else {
            errorMessage = "Missing page URL"
            isLoading = false
            return
        }

        if let cached = ImageCacheService.shared.cachedMemoryImage(for: url) {
            loadedImage = cached
            isLoading = false
            errorMessage = nil
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            let image = try await ImageCacheService.shared.image(for: url)
            if !Task.isCancelled {
                loadedImage = image
                isLoading = false
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}

private struct ConditionalPanGestureModifier: ViewModifier {
    let isEnabled: Bool
    let scale: CGFloat
    let containerSize: CGSize
    @Binding var offset: CGSize
    @Binding var baseOffset: CGSize

    func body(content: Content) -> some View {
        if isEnabled {
            content.gesture(
                DragGesture()
                    .onChanged { value in
                        let maxX = (containerSize.width * (scale - 1)) / 2
                        let maxY = (containerSize.height * (scale - 1)) / 2
                        let rawX = baseOffset.width + value.translation.width
                        let rawY = baseOffset.height + value.translation.height
                        offset = CGSize(
                            width: min(max(rawX, -maxX), maxX),
                            height: min(max(rawY, -maxY), maxY)
                        )
                    }
                    .onEnded { _ in
                        baseOffset = offset
                    }
            )
        } else {
            content
        }
    }
}
