import Foundation
import Observation
import WebKit

// Only parsed content lives in this bounded, per-site session. Never persist private pages or forms.
struct PageCache {
    private struct Entry {
        let url: URL
        let page: ForumPage
        let time: ContinuousClock.Instant
    }
    private var entries: [Entry] = []
    var count: Int { entries.count }
    static let capacity = 20

    mutating func insert(_ page: ForumPage, for url: URL, now: ContinuousClock.Instant = .now) {
        guard [.board, .thread, .authorTopics].contains(page.kind) else { return }
        entries.removeAll { $0.url == url || $0.time.duration(to: now) >= .seconds(900) }
        if entries.count >= Self.capacity { entries.removeFirst() }
        entries.append(Entry(url: url, page: page, time: now))
    }

    mutating func read(_ url: URL, staleAllowed: Bool = false, now: ContinuousClock.Instant = .now) -> ForumPage? {
        guard let i = entries.firstIndex(where: { $0.url == url }) else { return nil }
        let entry = entries[i]
        let age = entry.time.duration(to: now)
        if age >= .seconds(900) {
            entries.remove(at: i)
            return nil
        }
        guard staleAllowed || age < .seconds(entry.page.kind == .thread ? 120 : 45) else { return nil }
        entries.append(entries.remove(at: i))
        return entry.page
    }
}

@Observable
final class ReadingSession {
    let site: ForumSite
    let client: ForumClient
    let settings: ReadingSettings
    let network: NetworkState
    let store: WKWebsiteDataStore
    private var pages = PageCache()
    var foreground = true {
        didSet { if !foreground { cancelPreload() } }
    }
    var pageCount: Int { pages.count }
    private(set) var generation = 0

    private struct Pending {
        let url: URL
        let owner: UUID
        let time: ContinuousClock.Instant
        let task: Task<ForumPage?, Never>
    }

    @ObservationIgnored private var pending: Pending?
    #if DEBUG
    @ObservationIgnored var testLoader: (@MainActor (URL, Bool) async throws -> ForumPage)?
    #endif

    init(site: ForumSite, settings: ReadingSettings, network: NetworkState) {
        self.site = site
        self.settings = settings
        self.network = network
        #if DEBUG
        store = Reader.isPreview ? .nonPersistent() : .default()
        #else
        store = .default()
        #endif
        client = ForumClient(site: site, store: store)
    }

    var canPreload: Bool { foreground && settings.cacheEnabled && settings.preload && network.wifi }

    func clearCache() async {
        clearPages()
        await settings.images.clear()
    }

    func clearPages() {
        cancelPreload()
        pages = PageCache()
        generation += 1
        client.reset()
    }

    func cached(_ url: URL, staleAllowed: Bool = false) -> ForumPage? {
        guard settings.cacheEnabled else { return nil }
        return pages.read(url, staleAllowed: staleAllowed)
    }

    func store(_ page: ForumPage, for url: URL, generation: Int) {
        guard settings.cacheEnabled, self.generation == generation, site.trusted(url) else { return }
        pages.insert(page, for: url)
    }

    func request(_ url: URL, preloading: Bool) async throws -> ForumPage {
        #if DEBUG
        if let testLoader { return try await testLoader(url, preloading) }
        if Reader.isPreview { return Reader.preview(url, site: site) }
        #endif
        return try await client.load(url, preloading: preloading)
    }

    // Keep at most one next page, even when several lists are on the navigation stack.
    func preload(_ next: URL, after current: URL, owner: UUID) {
        guard canPreload, site.nextPage(next, after: current) != nil,
              pending?.url != next, cached(next) == nil else { return }
        switch site.destination(current) {
        case .board, .topic: break
        default: return
        }
        cancelPreload()
        let task = Task(priority: .utility) { [weak self] () -> ForumPage? in
            guard let self, self.canPreload, !Task.isCancelled else { return nil }
            return try? await self.request(next, preloading: true)
        }
        pending = Pending(url: next, owner: owner, time: .now, task: task)
    }

    func consume(_ next: URL) async -> ForumPage? {
        guard let pending, pending.url == next else { return nil }
        self.pending = nil
        guard pending.time.duration(to: .now) < .seconds(45) else {
            pending.task.cancel()
            return nil
        }
        return await withTaskCancellationHandler {
            await pending.task.value
        } onCancel: {
            pending.task.cancel()
        }
    }

    func cancelPreload(owner: UUID? = nil) {
        guard owner == nil || owner == pending?.owner else { return }
        pending?.task.cancel()
        pending = nil
    }
}
