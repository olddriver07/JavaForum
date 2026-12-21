import SwiftUI
import Network

@Observable
final class ReadingSettings {
    enum Appearance: String, CaseIterable {
        case system, light, dark
        var label: String {
            switch self {
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
        var scheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }
    }

    enum ImageMode: String, CaseIterable {
        case automatic, wifi, manual
        var label: String {
            switch self {
            case .automatic: "自动加载"
            case .wifi: "仅 Wi-Fi 自动加载"
            case .manual: "点击加载"
            }
        }
    }

    let images: ImagePipeline
    var gifAutoplay: Bool { didSet { storage?.set(gifAutoplay, forKey: "reader.gifAutoplay") } }
    func allowsDownloads(on network: NetworkState) -> Bool {
        imageMode == .automatic || (imageMode == .wifi && network.wifi)
    }

    private let storage: UserDefaults?
    var appearance: Appearance { didSet { storage?.set(appearance.rawValue, forKey: "reader.appearance") } }
    var imageMode: ImageMode { didSet { storage?.set(imageMode.rawValue, forKey: "reader.images") } }
    var showThumbnails: Bool { didSet { storage?.set(showThumbnails, forKey: "reader.thumbnails") } }
    var cacheEnabled: Bool { didSet { storage?.set(cacheEnabled, forKey: "reader.cache") } }
    var preload: Bool { didSet { storage?.set(preload, forKey: "reader.preload") } }

    init(storage: UserDefaults? = .standard) {
        #if DEBUG
        let storage = Reader.isPreview && storage === UserDefaults.standard ? nil : storage
        #endif
        self.storage = storage
        images = ImagePipeline(directory: storage === UserDefaults.standard ? ImagePipeline.cacheFolder : nil)
        gifAutoplay = storage?.object(forKey: "reader.gifAutoplay") as? Bool ?? true
        appearance = Appearance(rawValue: storage?.string(forKey: "reader.appearance") ?? "") ?? .system
        imageMode = ImageMode(rawValue: storage?.string(forKey: "reader.images") ?? "") ?? .automatic
        showThumbnails = storage?.object(forKey: "reader.thumbnails") as? Bool ?? true
        cacheEnabled = storage?.object(forKey: "reader.cache") as? Bool ?? true
        preload = storage?.object(forKey: "reader.preload") as? Bool ?? true
    }
}

// Unknown paths, Personal Hotspots and Low Data Mode never opt into speculative traffic.
@Observable
final class NetworkState {
    private(set) var wifi = false
    private var monitor: NWPathMonitor?

    static func allowsPrefetch(connected: Bool, wifi: Bool, expensive: Bool, constrained: Bool) -> Bool {
        connected && wifi && !expensive && !constrained
    }

    func start() {
        guard monitor == nil else { return }
        #if DEBUG
        if Reader.isPreview {
            wifi = !ProcessInfo.processInfo.arguments.contains("-offline-cellular")
            return
        }
        #endif
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.wifi = Self.allowsPrefetch(connected: path.status == .satisfied,
                    wifi: path.usesInterfaceType(.wifi) && !path.usesInterfaceType(.cellular),
                    expensive: path.isExpensive, constrained: path.isConstrained)
            }
        }
        monitor.start(queue: DispatchQueue(label: "JavaForum.Network"))
        self.monitor = monitor
    }
}

struct ReaderBackup: Codable {
    let appearance: String
    let images: String
    let gifAutoplay: Bool
    let thumbnails: Bool
    let cache: Bool
    let preload: Bool
    let routeMode: ForumRoutes.Mode
    let selectedHost: String

    init(settings: ReadingSettings, routes: ForumRoutes) {
        appearance = settings.appearance.rawValue
        images = settings.imageMode.rawValue
        gifAutoplay = settings.gifAutoplay
        thumbnails = settings.showThumbnails
        cache = settings.cacheEnabled
        preload = settings.preload
        routeMode = routes.mode
        selectedHost = routes.site.host
    }

    func review(routes: ForumRoutes) throws -> String {
        guard ReadingSettings.Appearance(rawValue: appearance) != nil,
              ReadingSettings.ImageMode(rawValue: images) != nil,
              ForumSite(host: selectedHost) != nil else { throw LocalBackupError.invalid }
        return "外观、阅读和网络偏好。"
            + (routes.hosts.contains(selectedHost) ? "使用已批准的线路 " + selectedHost + "。" : "原线路未在此设备批准，保留当前线路。")
    }

    func restore(settings: ReadingSettings, routes: ForumRoutes) throws {
        _ = try review(routes: routes)
        guard let style = ReadingSettings.Appearance(rawValue: appearance),
              let mode = ReadingSettings.ImageMode(rawValue: images) else { throw LocalBackupError.invalid }
        settings.appearance = style
        settings.imageMode = mode
        settings.gifAutoplay = gifAutoplay
        settings.showThumbnails = thumbnails
        settings.preload = preload
        settings.cacheEnabled = cache
        if routes.hosts.contains(selectedHost) { routes.select(selectedHost) }
        routes.mode = routeMode
    }
}
