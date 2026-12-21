import ImageIO
import SwiftUI

// Decode one frame ahead on a background executor. A long GIF is never expanded
// into an array of full-size bitmaps. Only small loops are kept for repeat playback.
actor GIFFrames {
    struct Frame: Sendable {
        let image: UIImage
        let delay: TimeInterval
    }

    private let data: Data
    private let pixels: Int
    private var source: CGImageSource?
    private var index: Int
    private var repeats = 0
    private var smallLoop: [Frame]?
    private var finished = false

    init(data: Data, pixels: Int, startingAt: Int = 0) {
        index = startingAt
        self.data = data
        self.pixels = pixels
    }

    func next() -> Frame? {
        guard !finished, !Task.isCancelled else { return nil }
        if source == nil {
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            guard let source, CGImageSourceGetCount(source) > 0 else { return nil }
            let count = CGImageSourceGetCount(source)
            let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            if let loops = gif?[kCGImagePropertyGIFLoopCount] as? Int {
                // ImageIO reports total plays (including the first). Zero indicates infinity.
                repeats = loops == 0 ? -1 : max(0, loops - 1 - index / count)
            }
            index %= count
        }
        guard let source else { return nil }
        let count = CGImageSourceGetCount(source)
        let frame: Frame
        if let smallLoop, index < smallLoop.count {
            frame = smallLoop[index]
        } else {
            guard index < count, let image = ImageAsset.frame(source, index: index, pixels: pixels) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            frame = Frame(image: image, delay: delay < 0.011 ? 0.1 : min(60, delay))
            if index == 0, repeats != 0, let cg = image.cgImage,
               cg.bytesPerRow * cg.height <= (3 * 1024 * 1024) / count {
                smallLoop = []
            }
            smallLoop?.append(frame)
        }
        index += 1
        if index == count {
            if repeats == 0 { finished = true }
            if repeats > 0 { repeats -= 1 }
            index = 0
        }
        return frame
    }
}

final class AnimatedPicture: UIImageView {
    private var asset: ImageAsset?
    private var playback: Task<Void, Never>?
    private var enabled = false
    private var maxPixels = 0
    private var nextFrame = 0
    var onFinish: (() -> Void)?

    func display(_ asset: ImageAsset, pixels: Int, playing: Bool) {
        if self.asset !== asset || pixels != maxPixels {
            stop()
            nextFrame = 0
            self.asset = asset
            maxPixels = pixels
            image = asset.image
        }
        enabled = playing
        updatePlayback()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePlayback()
    }

    func stop() {
        playback?.cancel()
        playback = nil
    }

    private func updatePlayback() {
        guard window != nil, enabled, let data = asset?.animation else { stop(); return }
        guard playback == nil else { return }
        let frames = GIFFrames(data: data, pixels: maxPixels, startingAt: nextFrame)
        playback = Task { [weak self] in
            var deadline = ContinuousClock.now
            while !Task.isCancelled, let frame = await frames.next() {
                if deadline > .now {
                    do { try await Task.sleep(until: deadline, clock: .continuous) }
                    catch { return }
                }
                guard !Task.isCancelled, self != nil else { return }
                self?.image = frame.image
                self?.nextFrame += 1
                deadline = .now.advanced(by: .seconds(frame.delay))
            }
            guard !Task.isCancelled else { return }
            self?.nextFrame = 0
            self?.playback = nil
            self?.enabled = false
            self?.onFinish?()
        }
    }
}

struct GIFImage: UIViewRepresentable {
    let asset: ImageAsset
    let playing: Bool
    let thumbnail: Bool
    let finished: () -> Void

    func makeUIView(context: Context) -> AnimatedPicture {
        let view = AnimatedPicture()
        view.clipsToBounds = true
        view.contentMode = thumbnail ? .scaleAspectFill : .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: AnimatedPicture, context: Context) {
        view.onFinish = finished
        view.display(asset, pixels: thumbnail ? 360 : 1024, playing: playing)
    }

    static func dismantleUIView(_ view: AnimatedPicture, coordinator: ()) { view.stop() }
}

struct GIFControl: View {
    let playing: Bool
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 5) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                Text("GIF").fontWeight(.bold)
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.67), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暂停 GIF" : "播放 GIF")
    }
}
