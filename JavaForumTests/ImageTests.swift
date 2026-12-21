import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import JavaForum

private actor SampleImageServer {
    private(set) var calls = 0
    let payload: Images.Payload

    init(_ data: Data, cacheable: Bool = true) {
        self.payload = Images.Payload(data: data, cacheable: cacheable)
    }

    func download(_ request: URLRequest) async throws -> Images.Payload {
        calls += 1
        try await Task.sleep(for: .milliseconds(50))
        return payload
    }
}

@MainActor
struct ImageTests {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "JavaForum-\(UUID().uuidString)")
    }
    private let image = URL(string: "https://example.invalid/preview.jpg")!
    private let dynamic = URL(string: "https://example.invalid/image.php?id=30")!

    @Test func animatedGIFWithoutExtensionHonorsTimingAndRepeats() async throws {
        let data = try Reader.previewImage(dynamic).data
        let asset = try ImageAsset.decode(data, pixels: 120)
        #expect(asset.image.size.width == 120)
        #expect(asset.animation != nil)
        let decoder = GIFFrames(data: data, pixels: 120)
        let frames = try await twoFrames(decoder)
        #expect(abs(frames.0.delay - 0.22) < 0.001)
        #expect(abs(frames.1.delay - 0.10) < 0.001)
        #expect(frames.0.image.pngData() != frames.1.image.pngData())
        for _ in 2..<16 { _ = await decoder.next() }
        let again = await decoder.next()
        #expect(again?.image.pngData() == frames.0.image.pngData())
        #expect(again?.delay == frames.0.delay)
        let still = try ImageAsset.decode(Reader.previewImage(image).data, pixels: 320)
        #expect(still.animation == nil && still.image.size.width == 320)
        #expect(throws: URLError.self) {
            try ImageAsset.decode(Data("not an image".utf8), pixels: 120)
        }
    }

    private func twoFrames(_ decoder: GIFFrames) async throws -> (GIFFrames.Frame, GIFFrames.Frame) {
        let first = await decoder.next()
        let second = await decoder.next()
        return try (#require(first), #require(second))
    }

    @Test func singleFrameAndFiniteGIFStopOnLastFrame() async throws {
        for repetitions in [-1, 1, 2, 3] {
            let count = repetitions == -1 ? 1 : 2
            let data = NSMutableData()
            let dest = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, count, nil))
            if repetitions >= 0 {
                CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: repetitions]] as CFDictionary)
            }
            for i in 0..<count {
                let frame = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 12)).image { context in
                    (i == 0 ? UIColor.blue : UIColor.yellow).setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 18, height: 12))
                }
                CGImageDestinationAddImage(dest, try #require(frame.cgImage), nil)
            }
            try #require(CGImageDestinationFinalize(dest))
            let result = try ImageAsset.decode(data as Data, pixels: 120)
            if count == 1 {
                #expect(result.animation == nil)
            } else {
                #expect(result.animation != nil)
                let frames = GIFFrames(data: data as Data, pixels: 120)
                for _ in 0..<repetitions { _ = try await twoFrames(frames) }
                #expect(await frames.next() == nil)
                let resume = GIFFrames(data: data as Data, pixels: 120, startingAt: repetitions * 2 - 1)
                #expect(await resume.next() != nil)
                #expect(await resume.next() == nil)
            }
        }
    }

    @Test func deduplicatedDownloadCacheAcrossSizesAndIsolatedByOrigin() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = try Reader.previewImage(image)
        let server = SampleImageServer(sample.data)
        let pipeline = ImagePipeline(directory: dir, fetch: server.download)
        async let small = pipeline.load(image, pixels: 120, site: .primary, useCache: true)
        async let large = pipeline.load(image, pixels: 480, site: .primary, useCache: true)
        let pair = try await (small, large)
        #expect(pair.0.image.size.width == 120)
        #expect(pair.1.image.size.width == 480)
        #expect(await server.calls == 1)
        #expect(await pipeline.diskUsage() == sample.data.count)
        let reread = try await pipeline.load(image, pixels: 120, site: .primary, useCache: true)
        #expect(reread === pair.0)
        await pipeline.trimMemory()
        let disk = ImagePipeline(directory: dir, fetch: server.download)
        let otherSize = try await disk.load(image, pixels: 150, site: .primary, useCache: true, allowDownload: false)
        #expect(otherSize.image.size.width == 150)
        let alternate = try #require(ForumSite(host: "www.buscdn.casa"))
        await #expect(throws: URLError.self) {
            try await disk.load(image, pixels: 120, site: alternate, useCache: true, allowDownload: false)
        }
        #expect(await server.calls == 1)
        await disk.clear()
        #expect(await disk.diskUsage() == 0)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func staleAndOversizeFilesAreEvictedAndNoStoreIsRespected() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = try Reader.previewImage(image)
        let server = SampleImageServer(sample.data)
        let capacity = sample.data.count
        let cache = ImagePipeline(directory: dir, capacity: capacity, fetch: server.download)
        _ = try await cache.load(image, pixels: 80, site: .primary, useCache: true)
        _ = try await cache.load(dynamic, pixels: 80, site: .primary, useCache: true)
        #expect(await cache.diskUsage() == capacity)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let file = try #require(files.first)
        #expect(file.lastPathComponent.count == 64 && !file.lastPathComponent.contains("image"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -8 * 86400)],
                                              ofItemAtPath: file.path)
        let restarted = ImagePipeline(directory: dir, fetch: server.download)
        #expect(await restarted.diskUsage() == 0)
        let privateServer = SampleImageServer(sample.data, cacheable: false)
        let privateCache = ImagePipeline(directory: dir, fetch: privateServer.download)
        _ = try await privateCache.load(image, pixels: 80, site: .primary, useCache: true)
        #expect(await privateCache.diskUsage() == 0)
        await #expect(throws: URLError.self) {
            try await privateCache.load(image, pixels: 80, site: .primary, useCache: true, allowDownload: false)
        }
    }

    @Test func clearingDuringDownloadPreventsLateCacheWritesAndManualModeUsesNoNetwork() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = try SampleImageServer(Reader.previewImage(image).data)
        let cache = ImagePipeline(directory: dir, fetch: server.download)
        await #expect(throws: URLError.self) {
            try await cache.load(image, pixels: 100, site: .primary, useCache: true, allowDownload: false)
        }
        #expect(await server.calls == 0)
        let download = Task { try await cache.load(image, pixels: 100, site: .primary, useCache: true) }
        for _ in 0..<100 {
            if await server.calls == 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        await cache.clear()
        _ = try await download.value
        #expect(await cache.diskUsage() == 0)
        _ = try await cache.load(image, pixels: 100, site: .primary, useCache: false)
        #expect(await server.calls == 2)
        #expect(await cache.diskUsage() == 0)
        #expect(Images.session.configuration.urlCache == nil)
    }
}
