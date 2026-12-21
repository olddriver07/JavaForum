import Foundation
import Observation
import WebKit

@Observable
final class Reader {
    let browser: ForumBrowser
    let session: ReadingSession
    let firstURL: URL
    private let query: String?
    private let id = UUID()
    private(set) var page: ForumPage?
    private(set) var loading = false
    private(set) var refreshCount = 0
    private(set) var error: String?
    private(set) var connectionFailed = false
    private(set) var showingStale = false
    private var failedURL: URL?
    private var currentURL: URL

    init(_ url: URL, session: ReadingSession, query: String? = nil) {
        self.session = session
        self.query = query
        firstURL = url
        currentURL = url
        browser = ForumBrowser(site: session.site, store: session.store)
    }

    func start() async {
        guard page == nil && error == nil else { return }
        await fetch(firstURL)
    }

    func refresh() async {
        stopPreloading()
        await fetch(firstURL, force: true)
    }

    func more() async {
        guard let next = page?.next, error == nil else { return }
        await fetch(next)
    }

    func retry() async { await fetch(failedURL ?? firstURL, force: true) }

    func nearEnd(_ itemID: String) {
        guard let page, !loading, error == nil, let next = page.next, session.canPreload else { return }
        let near: Bool
        switch page.kind {
        case .board: near = page.topics.count >= 8 && page.topics.suffix(3).contains { $0.id == itemID }
        case .thread: near = page.posts.count >= 8 && page.posts.suffix(3).contains { $0.id == itemID }
        default: near = false
        }
        if near { session.preload(next, after: currentURL, owner: id) }
    }

    func stopPreloading() { session.cancelPreload(owner: id) }

    private func request(_ url: URL) async throws -> ForumPage {
        #if DEBUG
        if Self.isPreview { return try await session.request(url, preloading: false) }
        #endif
        // Searching is a form submission and must remain in the original document.
        if session.site.destination(url) != .search {
            do { return try await session.request(url, preloading: false) }
            catch ForumError.loginCancelled { session.clearPages() }
            catch ForumError.layout { /* Some verification pages need their original scripts. */ }
        }
        try Task.checkCancellation()
        return try await browser.load(url, query: url == firstURL ? query : nil)
    }

    private func fetch(_ url: URL, force: Bool = false) async {
        guard !loading else { return }
        loading = true
        error = nil
        connectionFailed = false
        defer { loading = false }
        let generation = session.generation
        do {
            let incoming: ForumPage
            if !force, let saved = session.cached(url) {
                incoming = saved
            } else {
                if !force, let ahead = await session.consume(url) {
                    incoming = ahead
                } else {
                    try Task.checkCancellation()
                    incoming = try await request(url)
                }
                try Task.checkCancellation()
                session.store(incoming, for: url, generation: generation)
            }
            try Task.checkCancellation()
            if url == firstURL {
                page = incoming
                refreshCount += 1
                showingStale = false
            } else { page?.append(incoming) }
            currentURL = url
            failedURL = nil
        } catch is CancellationError {
            return
        } catch {
            connectionFailed = (error as? ForumError ?? .unavailable) == .unavailable
            if connectionFailed, page == nil, let cached = session.cached(url, staleAllowed: true) {
                page = cached
                showingStale = true
            }
            failedURL = url
            self.error = (error as? ForumError ?? .unavailable).localizedDescription
        }
    }
}
