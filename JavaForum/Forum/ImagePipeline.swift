import CryptoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers

nonisolated final class ImageAsset: Sendable {
    let image: UIImage
    let animation: Data?
    var cost: Int {
        guard let cg = image.cgImage else { return animation?.count ?? 0 }
        return cg.bytesPerRow * cg.height + (animation?.count ?? 0)
    }

    init(image: UIImage, animation: Data? = nil) {
        self.image = image
        self.animation = animation
    }

    static func decode(_ data: Data, pixels: Int) throws -> ImageAsset {
        guard let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0, let image = frame(source, index: 0, pixels: pixels) else {
            throw URLError(.cannotDecodeContentData)
        }
        let animated = CGImageSourceGetType(source) as String? == UTType.gif.identifier
            && CGImageSourceGetCount(source) > 1
        return ImageAsset(image: image, animation: animated ? data : nil)
    }

    static func frame(_ source: CGImageSource, index: Int, pixels: Int) -> UIImage? {
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

nonisolated enum Images {
    static func request(_ url: URL, site: ForumSite = .primary) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue(site.root.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("image/avif,image/webp,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    struct Payload: Sendable {
        let data: Data
        let cacheable: Bool
    }

    static func download(_ request: URLRequest) async throws -> Payload {
        #if DEBUG
        if await Reader.isPreview {
            guard let url = request.url, url.host == "example.invalid" else { throw URLError(.badURL) }
            return try await Reader.previewImage(url)
        }
        #endif
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
        let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard length > 0, length <= 48 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
        let control = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        let cacheable = !["private", "no-store", "no-cache", "max-age=0"].contains(where: control.contains)
        return try Payload(data: Data(contentsOf: file), cacheable: cacheable)
    }
}

// Downloads, file IO and thumbnail decoding stay off the main actor. Different sizes can
// share the same compressed bytes without keeping a full-size bitmap alive in each cell.
actor ImagePipeline {
    typealias Fetch = @Sendable (URLRequest) async throws -> Images.Payload
    static let cacheFolder = URL.cachesDirectory.appending(path: "JavaForumImages-v1", directoryHint: .isDirectory)
    static let maxDiskBytes = 96 * 1024 * 1024
    private let cache = NSCache<NSString, ImageAsset>()
    private let raw = NSCache<NSString, NSData>()
    private let fetch: Fetch
    private let directory: URL?
    private let capacity: Int
    private var generation = 0

    private struct Flight {
        let id = UUID()
        let task: Task<Images.Payload, Error>
        var users: Set<UUID> = []
    }
    private var flights: [String: Flight] = [:]

    init(directory: URL?, capacity: Int = maxDiskBytes, fetch: @escaping Fetch = Images.download) {
        self.directory = directory
        self.capacity = capacity
        self.fetch = fetch
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 160
        raw.totalCostLimit = 12 * 1024 * 1024
        raw.countLimit = 40
    }

    func load(_ url: URL, pixels: Int, site: ForumSite, useCache: Bool,
              allowDownload: Bool = true) async throws -> ImageAsset {
        try Task.checkCancellation()
        guard url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
            throw URLError(.badURL)
        }
        let key = keyFor(url, site: site)
        let variant = "\(key)-\(pixels)" as NSString
        let version = generation
        if useCache {
            if let result = cache.object(forKey: variant) { return result }
            if let data = raw.object(forKey: key as NSString) as Data? ?? diskRead(key) {
                if let result = try? ImageAsset.decode(data, pixels: pixels) {
                    remember(result, variant: variant, data: data, key: key)
                    return result
                }
                remove(key)
            }
        }
        guard allowDownload else { throw URLError(.dataNotAllowed) }
        let payload = try await download(Images.request(url, site: site), key: key)
        try Task.checkCancellation()
        if useCache, version == generation, let result = cache.object(forKey: variant) { return result }
        let result = try ImageAsset.decode(payload.data, pixels: pixels)
        try Task.checkCancellation()
        if useCache && payload.cacheable && version == generation {
            remember(result, variant: variant, data: payload.data, key: key)
            diskWrite(payload.data, key: key)
        }
        return result
    }

    private func keyFor(_ url: URL, site: ForumSite) -> String {
        SHA256.hash(data: Data((site.host + "\n" + url.absoluteString).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func hasDiskCopy(_ url: URL, site: ForumSite) -> Bool {
        guard let item = index?[keyFor(url, site: site)] else { return false }
        return !item.expired
    }

    private func remember(_ asset: ImageAsset, variant: NSString, data: Data, key: String) {
        if asset.cost <= cache.totalCostLimit / 2 {
            cache.setObject(asset, forKey: variant, cost: asset.cost)
        }
        if data.count <= raw.totalCostLimit / 2 {
            raw.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        }
    }

    private func download(_ request: URLRequest, key: String) async throws -> Images.Payload {
        let user = UUID()
        var flight = flights[key] ?? Flight(task: Task { [fetch] in try await fetch(request) })
        flight.users.insert(user)
        flights[key] = flight
        let id = flight.id
        defer { release(user, key: key, id: id) }
        return try await withTaskCancellationHandler {
            try await flight.task.value
        } onCancel: {
            Task { await self.release(user, key: key, id: id) }
        }
    }

    private func release(_ user: UUID, key: String, id: UUID) {
        guard var flight = flights[key], flight.id == id else { return }
        flight.users.remove(user)
        if flight.users.isEmpty {
            flight.task.cancel()
            flights[key] = nil
        } else {
            flights[key] = flight
        }
    }

    func trimMemory() {
        cache.removeAllObjects()
        raw.removeAllObjects()
    }

    func clear() {
        generation += 1
        trimMemory()
        flights.removeAll()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        index = nil
        total = 0
    }

    // Only response bytes are written. Filenames never contain URLs, identifiers or cookies.
    private struct Record {
        let bytes: Int
        let time: Date
        var expired: Bool { time.timeIntervalSinceNow < -7 * 86_400 }
    }
    private var index: [String: Record]?
    private var total = 0

    func diskUsage() -> Int {
        scanIfNeeded()
        return total
    }

    private func scanIfNeeded() {
        guard index == nil, let directory else { return }
        index = [:]
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = try? FileManager.default.contentsOfDirectory(at: directory,
                                    includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        for url in files ?? [] {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let bytes = values.fileSize, let time = values.contentModificationDate else { continue }
            let record = Record(bytes: bytes, time: time)
            if record.expired || record.bytes > capacity {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            index?[url.lastPathComponent] = record
            total += bytes
        }
        evictIfNeeded()
    }

    private func remove(_ key: String) {
        if let directory { try? FileManager.default.removeItem(at: directory.appending(path: key)) }
        if let record = index?.removeValue(forKey: key) { total -= record.bytes }
    }

    private func evictIfNeeded() {
        while total > capacity, let oldest = index?.min(by: { $0.value.time < $1.value.time }) {
            remove(oldest.key)
        }
    }

    private func diskRead(_ key: String) -> Data? {
        scanIfNeeded()
        guard let directory, let record = index?[key] else { return nil }
        guard !record.expired, let data = try? Data(contentsOf: directory.appending(path: key)) else {
            remove(key)
            return nil
        }
        return data
    }

    private func diskWrite(_ data: Data, key: String) {
        guard let directory, data.count <= min(capacity, 12 * 1024 * 1024), index?[key] == nil else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appending(path: key), options: [.atomic, .completeFileProtection])
            index?[key] = Record(bytes: data.count, time: Date())
            total += data.count
            evictIfNeeded()
        } catch {
            // A full or protected cache must not prevent displaying the downloaded image.
        }
    }
}
