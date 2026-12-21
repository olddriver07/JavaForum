import Foundation
import Testing
import WebKit
@testable import JavaForum

@MainActor
struct ReadingTests {
    private let site = ForumSite.primary
    private func session() -> ReadingSession {
        let network = NetworkState()
        network.start()
        return ReadingSession(site: site, settings: ReadingSettings(storage: nil), network: network)
    }

    @Test func settingsSurviveRelaunchAndNeverUseSharedDefaultsInTests() throws {
        let name = "JavaForumTest-\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        let first = ReadingSettings(storage: storage)
        #expect(first.appearance == .system && first.imageMode == .automatic)
        #expect(first.gifAutoplay && first.cacheEnabled && first.preload && first.showThumbnails)
        first.appearance = .dark
        first.imageMode = .manual
        first.gifAutoplay = false
        first.cacheEnabled = false
        first.showThumbnails = false
        first.preload = false
        let second = ReadingSettings(storage: storage)
        #expect(second.appearance == .dark && second.imageMode == .manual)
        #expect(!second.gifAutoplay && !second.cacheEnabled && !second.showThumbnails && !second.preload)
        #expect(!second.allowsDownloads(on: NetworkState()))
        #expect(ReadingSettings(storage: nil).gifAutoplay)
    }

    @Test func dataSavingNeverSpeculatesOnLimitedPaths() {
        for connected in [true, false] {
            for wifi in [true, false] {
                for expensive in [true, false] {
                    for constrained in [true, false] {
                        let allowed = NetworkState.allowsPrefetch(connected: connected, wifi: wifi,
                                                                  expensive: expensive, constrained: constrained)
                        #expect(allowed == (connected && wifi && !expensive && !constrained))
                    }
                }
            }
        }
        let offline = NetworkState()
        let settings = ReadingSettings(storage: nil)
        settings.imageMode = .wifi
        #expect(!settings.allowsDownloads(on: offline))
        offline.start()
        #expect(settings.allowsDownloads(on: offline))
        settings.imageMode = .manual
        #expect(!settings.allowsDownloads(on: offline))
    }

    @Test func parsedCacheRespectsPageTypeLifetimesAndRecency() throws {
        var cache = PageCache()
        let now = ContinuousClock.now
        let board = Reader.preview(site.board, site: site)
        let url = try #require(board.topics.first?.url)
        let thread = Reader.preview(url, site: site)
        cache.insert(Reader.preview(site.favorites, site: site), for: site.favorites)
        cache.insert(Reader.preview(site.search, site: site), for: site.search)
        #expect(cache.count == 0)
        cache.insert(board, for: site.board, now: now)
        cache.insert(thread, for: url, now: now)
        #expect(cache.read(site.board, now: now + .seconds(44))?.topics.count == 20)
        #expect(cache.read(site.board, now: now + .seconds(45)) == nil)
        #expect(cache.read(url, now: now + .seconds(119))?.posts.count == 9)
        #expect(cache.read(url, now: now + .seconds(120)) == nil)
        #expect(cache.read(url, staleAllowed: true, now: now + .seconds(899)) != nil)
        #expect(cache.read(url, staleAllowed: true, now: now + .seconds(900)) == nil)
        cache = PageCache()
        for topic in board.topics { cache.insert(thread, for: topic.url) }
        #expect(cache.read(url) != nil)
        cache.insert(board, for: site.board)
        #expect(cache.count == 20)
        #expect(cache.read(board.topics[1].url) == nil)
        #expect(cache.read(url) != nil)
    }

    @Test func readerSharesCacheAndRefreshBypassesSavedSnapshot() async throws {
        let session = session()
        var calls = 0
        session.testLoader = { url, _ in
            calls += 1
            return Reader.preview(url, site: site)
        }
        let first = Reader(site.board, session: session)
        await first.start()
        let another = Reader(site.board, session: session)
        await another.start()
        #expect(calls == 1 && session.pageCount == 1)
        await another.refresh()
        #expect(calls == 2)
        #expect(another.page?.topics.map(\.id) == first.page?.topics.map(\.id))
        let token = session.generation
        session.clearPages()
        let page = try #require(another.page)
        session.store(page, for: site.board, generation: token)
        session.store(page, for: try #require(ForumSite(host: "www.sample.example")).board, generation: session.generation)
        #expect(session.pageCount == 0)
        session.settings.cacheEnabled = false
        await Reader(site.board, session: session).start()
        #expect(calls == 3 && session.pageCount == 0 && !session.canPreload)
    }

    @Test func prefetchOnlyLastThreeRowsAndOnlyNextPageOnce() async throws {
        let session = session()
        var requests: [Bool] = []
        session.testLoader = { url, ahead in
            requests.append(ahead)
            return Reader.preview(url, site: site)
        }
        let reader = Reader(site.board, session: session)
        await reader.start()
        reader.nearEnd("17")
        await Task.yield()
        #expect(requests == [false])
        reader.nearEnd("18")
        reader.nearEnd("19")
        reader.nearEnd("20")
        await reader.more()
        #expect(requests == [false, true])
        #expect(reader.page?.topics.map(\.id) == (1...40).map(String.init))
        #expect(reader.page?.next == nil)
        #expect(session.pageCount == 2)
        await reader.more()
        #expect(requests.count == 2)
    }

    @Test func prefetchCancellationFailureAndUnsupportedPages() async throws {
        let session = session()
        let reader = Reader(site.board, session: session)
        await reader.start()
        let next = try #require(reader.page?.next)
        let owner = UUID()
        var requests: [Bool] = []
        session.testLoader = { url, ahead in
            requests.append(ahead)
            if ahead { throw ForumError.unavailable }
            return Reader.preview(url, site: site)
        }
        let favorites = site.favorites.appending(queryItems: [.init(name: "page", value: "2")])
        session.preload(favorites, after: site.favorites, owner: owner)
        session.preload(site.board, after: site.board, owner: owner)
        session.settings.preload = false
        reader.nearEnd("19")
        #expect(await session.consume(next) == nil)
        session.settings.preload = true
        reader.nearEnd("20")
        reader.stopPreloading()
        #expect(await session.consume(next) == nil)
        #expect(requests.isEmpty)
        reader.nearEnd("18")
        await reader.more()
        #expect(requests == [true, false])
        #expect(reader.page?.topics.count == 40 && reader.error == nil)
    }

    // Use only an in-memory browser and synthetic HTML. No real site or account is contacted.
    private func serve(_ source: String, in view: WKWebView, redirect: URL? = nil, length: Int? = nil) async throws {
        _ = try await view.callAsyncJavaScript("""
            globalThis.fetch = async (address, options) => {
                if (options.credentials !== 'same-origin' || options.mode !== 'same-origin') throw TypeError();
                const res = new Response(html, {headers: {'Content-Length': String(size)}});
                Object.defineProperty(res, 'url', {value: redirect || String(address)});
                return res;
            };
            return true
            """, arguments: ["html": source, "redirect": redirect?.absoluteString ?? "",
                             "size": length ?? source.utf8.count], in: nil, contentWorld: .defaultClient)
    }

    @Test func sharedInertReaderParsesRealMarkupAndRecognizesGIFSources() async throws {
        let client = ForumClient(site: site, store: .nonPersistent())
        let view = try await client.context()
        let board = """
          <table id="threadlisttableid"><tbody id="normalthread_22"><tr><td>
          <div class="post_infolist_tit"><a href="forum.php?mod=viewthread&amp;tid=22">图文主题</a>
          <a href="forum.php?mod=viewthread&amp;tid=22"><img src="test.gif"></a></div>
          </td></tr></tbody></table>
          <div class="pg"><a class="nxt" href="forum.php?mod=forumdisplay&amp;fid=2&amp;page=2">下一页</a></div>
          <script>document.body.innerHTML = ''</script>
          """
        try await serve(board, in: view)
        let result = try await client.load(site.board, preloading: false)
        #expect(result.topics.count == 1 && result.next != nil)
        #expect(result.topics.first?.title == "图文主题")
        let topic = try #require(result.topics.first)
        #expect(topic.images.first?.path == "/forum/test.gif")
        let post = """
          <div id="postlist"><div id="post_1" class="nthread_postbox nthread_firstpostbox">
          <table><tr><td class="t_f" id="postmessage_1">动图
          <img zoomfile="attachment.php?id=123" src="preview.png"><img src="movie.GIF?token=test">
          <img src="static/image/smiley/test.gif" alt="笑"></td></tr></table></div>
          <div class="nthread_postbox" id="post_2"><table><tr><td class="t_f" id="postmessage_2">
          <img file="//images.example.invalid/anim.gif" src="placeholder.jpg">
          </td></tr></table></div></div>
          """
        try await serve(post, in: view)
        let thread = try await client.load(topic.url, preloading: true)
        #expect(thread.posts.count == 2)
        #expect(thread.posts.first?.blocks.compactMap(\.image).map(\.lastPathComponent) == ["attachment.php", "movie.GIF"])
        #expect(thread.posts.last?.blocks.first?.image?.absoluteString == "https://images.example.invalid/anim.gif")
        let context = try await client.context()
        #expect(context === view)
        let loaded = try await view.callAsyncJavaScript(
            "return [document.images.length, globalThis.forumRequests.size, performance.getEntriesByType('resource').length]",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(loaded as? [Int] == [0, 0, 0])
        client.reset()
        let fresh = try await client.context()
        #expect(fresh !== view)
    }

    @Test func inertReaderRejectsLoginCrossOriginAndLargePreload() async throws {
        let client = ForumClient(site: site, store: .nonPersistent())
        let view = try await client.context()
        let login = "<input type='password'>"
        try await serve(login, in: view)
        await #expect(throws: ForumError.loginCancelled) {
            try await client.load(site.board, preloading: false)
        }
        try await serve(login, in: view, length: ForumClient.preloadLimit + 1)
        await #expect(throws: ForumError.layout) {
            try await client.load(site.board, preloading: true)
        }
        try await serve(login + String(repeating: "x", count: ForumClient.preloadLimit), in: view, length: 0)
        await #expect(throws: ForumError.layout) {
            try await client.load(site.board, preloading: true)
        }
        try await serve(login, in: view, redirect: URL(string: "https://example.invalid/"))
        await #expect(throws: ForumError.layout) {
            try await client.load(site.board, preloading: false)
        }
        await #expect(throws: ForumError.layout) {
            try await client.load(site.search, preloading: false)
        }
    }

    @Test func favoriteStatusReusesShortLivedLookupInsideReaderOnly() async throws {
        let client = ForumClient(site: site, store: .nonPersistent())
        let view = try await client.context()
        let topics = Reader.preview(site.board, site: site).topics
        _ = try await view.callAsyncJavaScript("""
            globalThis.lookups = 0;
            globalThis.fetch = async address => {
                globalThis.lookups++;
                return {ok: true, url: address, text: async () =>
                    '<ul id="favorite_ul"><li id="fav_6"><a href="forum.php?mod=viewthread&tid=1">a</a></li></ul>'};
            };
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let a = try await Favorites.submit(.status, topic: topics[1], in: view)
        let b = try await Favorites.submit(.status, topic: topics[0], in: view)
        let c = try await Favorites.submit(.status, topic: topics[2], in: view)
        #expect(!a && b && !c)
        let count = try await view.callAsyncJavaScript("return globalThis.lookups", arguments: [:],
                                                       in: nil, contentWorld: .defaultClient)
        #expect(count as? Int == 1)
    }

    @Test func cancelledReaderStopsOnlyItsOwnInFlightRequest() async throws {
        let client = ForumClient(site: site, store: .nonPersistent())
        let view = try await client.context()
        _ = try await view.callAsyncJavaScript("""
            globalThis.aborted = 0;
            globalThis.fetch = async (address, options) => new Promise((resolve, reject) => {
                options.signal.addEventListener('abort', () => {
                    globalThis.aborted++;
                    reject(new DOMException('cancelled', 'AbortError'));
                }, {once: true});
            });
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let read = Task { try await client.load(site.board, preloading: true) }
        var started = false
        for _ in 0..<80 {
            let count = try await view.callAsyncJavaScript("return globalThis.forumRequests?.size ?? 0",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
            if count as? Int == 1 { started = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        read.cancel()
        try #require(started)
        await #expect(throws: CancellationError.self) { try await read.value }
        let state = try await view.callAsyncJavaScript("return [globalThis.aborted, globalThis.forumRequests.size]",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(state as? [Int] == [1, 0])
        try await serve("<input type='password'>", in: view)
        await #expect(throws: ForumError.loginCancelled) {
            try await client.load(site.board, preloading: false)
        }
    }

    @Test func shellFavoriteAddAndRemoveValidateOriginalControlAndSubmittedRow() async throws {
        let client = ForumClient(site: site, store: .nonPersistent())
        let view = try await client.context()
        let topic = try #require(Reader.preview(site.board, site: site).topics.first)
        _ = try await view.callAsyncJavaScript("""
            const base = 'home.php?mod=spacecp&ac=favorite';
            globalThis.saved = false;
            globalThis.actions = [];
            globalThis.fetch = async (address, opts) => {
                const url = new URL(address);
                let html = '';
                if (url.searchParams.get('mod') === 'viewthread') {
                    globalThis.actions.push(1);
                    html = '<div id="postlist"><div id="p_btn"><a id="k_favorite" href="' + base +
                        '&type=thread&id=1">收藏</a></div></div>';
                } else if (url.searchParams.get('do') === 'favorite') {
                    html = '<form id="delform" method="post" action="' + base + '&op=delete"><ul id="favorite_ul">' +
                        (globalThis.saved ? '<li id="fav_3"><a href="forum.php?mod=viewthread&tid=1">a</a>' +
                            '<a id="a_delete_3" href="' + base + '&op=delete&favid=3">删除</a>' +
                            '<input type="checkbox" name="favorite[]" value="3"></li>' : '') +
                        '</ul><button type="submit" name="delsubmit">提交</button></form>';
                } else if (url.searchParams.get('op') === 'delete') {
                    if (opts.method !== 'POST' || opts.body.getAll('favorite[]').join() !== '3') throw Error();
                    globalThis.actions.push(3);
                    globalThis.saved = false;
                } else if (url.searchParams.get('id') === '1') {
                    globalThis.actions.push(2);
                    globalThis.saved = true;
                } else throw Error();
                return {ok:true, url: address, text: async () => html};
            };
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let before = try await Favorites.submit(.status, topic: topic, in: view)
        let saved = try await Favorites.submit(.add, topic: topic, in: view)
        let after = try await Favorites.submit(.status, topic: topic, in: view)
        let removed = try await Favorites.submit(.remove, topic: topic, in: view)
        #expect(!before && saved && after && !removed)
        let result = try await view.callAsyncJavaScript("return globalThis.actions",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(result as? [Int] == [1, 2, 3])
    }
}

extension ReadingTests {
    @Test func localBackupIsValidatedAndDoesNotContainAccountOrCache() throws {
        let original = ReadingSettings(storage: nil)
        original.appearance = .light
        original.showThumbnails = false
        let routes = ForumRoutes(storage: nil)
        routes.mode = .automatic
        let packed = try LocalBackup.encode(ReaderBackup(settings: original, routes: routes), for: "JavaForum")
        let fresh = ReadingSettings(storage: nil)
        let target = ForumRoutes(storage: nil)
        let decoded = try LocalBackup<ReaderBackup>.decode(packed, for: "JavaForum")
        try decoded.content.restore(settings: fresh, routes: target)
        #expect(fresh.appearance == .light)
        #expect(fresh.showThumbnails == false)
        #expect(target.mode == .automatic)
        #expect(throws: LocalBackupError.self) { try LocalBackup<ReaderBackup>.decode(packed, for: "Other") }
        let fields = try #require(JSONSerialization.jsonObject(with: packed) as? [String: Any])
        #expect(Set(fields.keys) == ["application", "version", "exportedAt", "content"])
        var wrong = fields
        wrong["version"] = 500
        let future = try JSONSerialization.data(withJSONObject: wrong)
        #expect(throws: LocalBackupError.self) { try LocalBackup<ReaderBackup>.decode(future, for: "JavaForum") }
    }
}
