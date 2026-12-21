import SwiftUI

extension EnvironmentValues {
    @Entry var viewerPresented = false
}

struct Photo: Identifiable {
    let id = UUID()
    let asset: ImageAsset
    let url: URL
}

struct PostImage: View {
    let url: URL
    var showPhoto: ((Photo) -> Void)?
    private var thumbnail: Bool { showPhoto == nil }
    @Environment(ReadingSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.viewerPresented) private var viewerPresented
    @State private var photo: Photo?
    @State private var visible = false
    @State private var failed = false
    @State private var attempt = 0
    @State private var overridePlayback: Bool?
    @State private var aspect: CGFloat?

    private var autoplay: Bool { session.settings.gifAutoplay && !reduceMotion }
    private var play: Bool { overridePlayback ?? autoplay }
    private var automatic: Bool { session.settings.allowsDownloads(on: session.network) }

    private struct Load: Equatable {
        let visible: Bool
        let automatic: Bool
        let attempt: Int
    }

    var body: some View {
        Group {
            if let photo {
                if let showPhoto {
                    Button { showPhoto(photo) } label: { media(photo) }
                        .buttonStyle(.plain)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel(photo.asset.animation == nil ? "全屏查看图片" : "全屏查看 GIF")
                        .overlay(alignment: .bottomLeading) {
                            if photo.asset.animation != nil {
                                GIFControl(playing: play) { overridePlayback = !play }.padding(.leading, 7)
                            }
                        }
                } else {
                    media(photo)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("帖子配图")
                }
            } else if let aspect, !thumbnail {
                Color.clear.aspectRatio(aspect, contentMode: .fit)
                    .overlay { placeholder }
            } else {
                placeholder
                    .frame(maxWidth: .infinity, minHeight: thumbnail ? 82 : 110)
                    .background(.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .onChange(of: autoplay) { overridePlayback = nil }
        .task(id: Load(visible: visible, automatic: automatic, attempt: attempt)) {
            // A single post can contain many large images inside the same List cell.
            // Release offscreen bitmaps with a local copy, keeping their measured aspect ratio.
            if !visible {
                guard !thumbnail, photo != nil, session.settings.cacheEnabled else { return }
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled, await session.settings.images.hasDiskCopy(url, site: session.site),
                   !Task.isCancelled { photo = nil }
                return
            }
            guard photo == nil else { return }
            failed = false
            do {
                let asset = try await session.settings.images.load(url, pixels: thumbnail ? 360 : 1200,
                    site: session.site, useCache: session.settings.cacheEnabled,
                    allowDownload: automatic || attempt > 0)
                try Task.checkCancellation()
                aspect = asset.image.size.width / max(1, asset.image.size.height)
                photo = Photo(asset: asset, url: url)
            } catch let error as URLError where error.code == .dataNotAllowed && !automatic && attempt == 0 {
                // Keep the explicit "加载图片" affordance on a cache miss in data-saving modes.
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    @ViewBuilder private func media(_ photo: Photo) -> some View {
        if photo.asset.animation != nil {
            Color.clear
                .aspectRatio(thumbnail ? 108.0 / 82 : aspect, contentMode: .fit)
                .overlay {
                    GIFImage(asset: photo.asset, playing: visible && !viewerPresented && phase == .active && play,
                             thumbnail: thumbnail) { overridePlayback = false }
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
        } else {
            Image(uiImage: photo.asset.image).resizable()
                .aspectRatio(contentMode: thumbnail ? .fill : .fit)
        }
    }

    @ViewBuilder private var placeholder: some View {
        if thumbnail && (failed || !automatic) {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
                .accessibilityLabel("未加载的配图")
        } else if failed || (!automatic && attempt == 0) {
            let title = failed ? "重新加载图片" : "加载图片"
            Button { attempt += 1 } label: {
                Label(title, systemImage: failed ? "arrow.clockwise" : "photo").padding()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(title)
        } else {
            ProgressView()
        }
    }
}

struct PhotoViewer: View {
    let photo: Photo
    @Environment(ReadingSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var fullImage: ImageAsset?
    @State private var overridePlayback: Bool?
    private var play: Bool { overridePlayback ?? (session.settings.gifAutoplay && !reduceMotion) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            ZoomImage(asset: fullImage ?? photo.asset, playing: phase == .active && play) { overridePlayback = false }
                .ignoresSafeArea()
                .task {
                    guard fullImage == nil, photo.asset.animation == nil else { return }
                    fullImage = try? await session.settings.images.load(photo.url, pixels: 3200, site: session.site,
                                                                       useCache: session.settings.cacheEnabled)
                }
            HStack {
                if photo.asset.animation != nil {
                    GIFControl(playing: play) { overridePlayback = !play }
                        .accessibilityIdentifier("fullscreen-gif")
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .gray)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭图片")
            }
            .padding(.horizontal, 14)
        }
    }
}

private struct ZoomImage: UIViewRepresentable {
    let asset: ImageAsset
    let playing: Bool
    let finished: () -> Void
    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image: asset.image) }
    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.picture.onFinish = finished
        view.picture.display(asset, pixels: 1600, playing: playing)
    }
    static func dismantleUIView(_ view: ZoomScrollView, coordinator: ()) { view.picture.stop() }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    let picture: AnimatedPicture
    private var previousSize: CGSize = .zero

    init(image: UIImage) {
        picture = AnimatedPicture(image: image)
        super.init(frame: .zero)
        addSubview(picture)
        contentSize = picture.bounds.size
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != previousSize, bounds.width > 0, bounds.height > 0 else { return }
        previousSize = bounds.size
        let fit = min(bounds.width / picture.bounds.width, bounds.height / picture.bounds.height)
        minimumZoomScale = fit
        maximumZoomScale = fit * 6
        zoomScale = fit
        scrollViewDidZoom(self)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - picture.frame.height) / 2),
                                    left: max(0, (bounds.width - picture.frame.width) / 2),
                                    bottom: 0, right: 0)
    }

    @objc private func doubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = recognizer.location(in: picture)
            let width = bounds.width / (minimumZoomScale * 3)
            let height = bounds.height / (minimumZoomScale * 3)
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2,
                            width: width, height: height), animated: true)
        }
    }
}
