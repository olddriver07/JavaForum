import Foundation
import Testing
import WebKit
@testable import JavaForum

@MainActor
struct RouteTests {
    private let home = ForumSite.primary
    private let alternate = ForumSite(host: "www.busdmm.casa")!
    private func ok(_ ms: Int) -> RouteReading { .init(page: .verification, milliseconds: ms) }
    private let down = RouteReading(page: .unreachable, milliseconds: nil)

    @Test func allScreensUseOnlyTheirCurrentOrigin() async throws {
        let thread = alternate.root.appending(path: "forum/forum.php")
            .appending(queryItems: [.init(name: "mod", value: "viewthread"), .init(name: "tid", value: "12")])
        let author = try #require(alternate.authorTopics("17"))
        #expect(alternate.destination(alternate.board) == .board(.main))
        #expect(alternate.destination(alternate.search) == .search)
        #expect(alternate.destination(alternate.favorites) == .favorites)
        #expect(alternate.destination(thread) == .topic("12"))
        #expect(alternate.destination(author) == .authorTopics("17"))
        #expect(alternate.isLogin(alternate.login))
        #expect(!home.isLogin(alternate.login))
        #expect(!alternate.trusted(home.board))
        #expect(!alternate.trusted(URL(string: "https://www.busdmm.casa.invalid/forum/")!))
        #expect(!alternate.trusted(URL(string: "http://www.busdmm.casa/forum/")!))
        #expect(!alternate.trusted(URL(string: "https://www.busdmm.casa:8888/forum/")!))
        #expect(alternate.nextPage(home.board.appending(queryItems: [.init(name: "page", value: "2")]), after: alternate.board) == nil)
        #expect(Images.request(thread, site: alternate).value(forHTTPHeaderField: "Referer") == alternate.root.absoluteString)
        let view = try await document("""
        <table id="threadlisttableid"><tbody id="normalthread_12"><tr><td>
        <div class="post_infolist_tit"><a href="forum.php?mod=viewthread&tid=12">示例</a></div>
        </td></tr></tbody></table>
        <div class="pg"><a class="nxt" href="forum.php?mod=forumdisplay&fid=2&page=2">下页</a></div>
        """)
        let page = try await ForumParser.read(view)
        let validated = try ForumParser.validate(page, at: alternate.board, site: alternate)
        #expect(validated.topics.first?.url == thread)
        #expect(validated.next?.host == alternate.host)
        #expect(throws: ForumError.layout) { try ForumParser.validate(page, at: alternate.board, site: home) }
    }

    @Test func boardIdentitySurvivesRouteChangesAndPagination() throws {
        let route = try #require(ForumSite(host: "www.cdnbus.casa"))
        let second = route.boardURL(.second)
        #expect(second.absoluteString == "https://www.cdnbus.casa/forum/forum.php?mod=forumdisplay&fid=36")
        #expect(route.destination(second) == .board(.second))
        #expect(home.destination(second) == nil)
        let next = second.appending(queryItems: [.init(name: "page", value: "2")])
        #expect(route.nextPage(next, after: second) == next)
        #expect(route.nextPage(next, after: route.board) == nil)
        #expect(route.nextPage(route.board.appending(queryItems: [.init(name: "page", value: "2")]), after: second) == nil)
        #expect(route.destination(second.appending(queryItems: [.init(name: "fid", value: "2")])) == nil)
    }

    @Test func heatPagesKeepRankingWithoutChangingOtherBoardLinks() throws {
        for board in ForumBoard.allCases {
            let base = home.boardURL(board)
            let heat = base.appending(queryItems: [.init(name: "filter", value: "heat"),
                                                   .init(name: "orderby", value: "heats")])
            let next = base.appending(queryItems: [.init(name: "page", value: "2")])
            let third = base.appending(queryItems: [.init(name: "page", value: "3")])
            let ranked = try #require(home.nextPage(next, after: heat))
            #expect(home.boardFilters(ranked) == home.boardFilters(heat))
            #expect(home.nextPage(ranked, after: heat) == ranked)
            let nextRanked = try #require(home.nextPage(third, after: ranked))
            #expect(home.boardFilters(nextRanked) == home.boardFilters(heat))
            #expect(home.nextPage(third, after: heat) == nil)
            #expect(home.nextPage(next, after: base) == next)
            #expect(home.nextPage(next.appending(queryItems: [.init(name: "filter", value: "hot")]), after: heat) == nil)
        }
    }

    private func document(_ markup: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString(#"<meta http-equiv="Content-Security-Policy" content="default-src 'none'">"# + markup,
                            baseURL: alternate.board)
        for _ in 0..<150 {
            if !view.isLoading, view.url == alternate.board { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading && view.url == alternate.board)
        return view
    }

    @Test func onlyTrustMatchingPublishedLinksInPermanentAddressRow() async throws {
        let view = try await document("""
        <div class="row">
          <div><strong>永久域名：</strong><a href="https://www.javbus.com">https://www.javbus.com</a></div>
          <div><strong>防屏蔽地址：</strong><a href="https://www.good.example/">https://www.good.example</a></div>
          <div><strong>防屏蔽地址：</strong><a href="https://www.other.example">https://www.good.example</a></div>
          <div><strong>防屏蔽地址：</strong><a href="https://www.path.example/login">https://www.path.example/login</a></div>
          <div><strong>防屏蔽地址：</strong><a href="http://www.http.example">http://www.http.example</a></div>
          <div><strong>广告</strong><a href="https://www.bad.example">https://www.bad.example</a></div>
        </div>
        <div class="row"><div><strong>防屏蔽地址：</strong><a href="https://www.elsewhere.example">https://www.elsewhere.example</a></div></div>
        """)
        let value = try await view.callAsyncJavaScript(SiteDirectory.parser + "\nreturn publishedSites(document)",
                                                       arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(value as? [String] == ["www.good.example"])
        for host in ["www.test.example:123", "www.user@example.org", "127.0.0.1", "www.localhost",
                     "www.bad.example?x", "www.invalid.example/path", "www.foo.invalid\n"] {
            #expect(ForumSite(host: host) == nil)
        }
    }

    @Test func anonymousProbeRecognizesOnlyExpectedForumResponses() {
        let config = RouteProbe.configuration()
        #expect(config.httpCookieStorage == nil && !config.httpShouldSetCookies)
        #expect(config.urlCredentialStorage == nil && config.urlCache == nil)
        let verify = alternate.root.appending(path: "doc/driver-verify")
        let page = "<title>JavBus</title><form action='/doc/driver-verify'>"
        #expect(RouteReading.evaluate(site: alternate, url: verify, status: 200, html: page, milliseconds: 50) == ok(50))
        #expect(RouteReading.evaluate(site: alternate, url: alternate.board, status: 200, html: "threadlisttableid mod=viewthread", milliseconds: 11).page == .board)
        #expect(!RouteReading.evaluate(site: alternate, url: alternate.board, status: 200, html: "access denied", milliseconds: 1).usable)
        #expect(!RouteReading.evaluate(site: home, url: verify, status: 200, html: page, milliseconds: 1).usable)
        #expect(!RouteReading.evaluate(site: alternate, url: verify, status: 403, html: page, milliseconds: 1).usable)
    }

    @Test func rankingKeepsTheActiveRouteUnlessAutoIsEnabledAndFaster() {
        let routes = ForumRoutes(storage: nil)
        let speeds = [home.host: ok(800), alternate.host: ok(180)]
        routes.record(speeds, atLaunch: true)
        #expect(routes.recommended == alternate.host && routes.site == home)
        routes.mode = .fixed
        routes.record(speeds, atLaunch: true)
        #expect(routes.site == home)
        routes.mode = .automatic
        routes.record(speeds, atLaunch: false)
        #expect(routes.site == home)
        routes.record(speeds, atLaunch: true)
        #expect(routes.site == alternate)
        routes.record([home.host: ok(150), alternate.host: ok(180)], atLaunch: true)
        #expect(routes.site == alternate)
        routes.record([home.host: ok(700), alternate.host: down], atLaunch: true)
        #expect(routes.recommended == home.host && routes.site == home)
        routes.record([home.host: down, alternate.host: down], atLaunch: true)
        #expect(routes.recommended == nil && routes.site == home)
        #expect(routes.history(for: home.host).count == 5)
    }

    @Test func newHostsRequireExplicitApprovalAndSettingsSurviveRelaunch() async throws {
        let suite = "JavaForum.offline.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let routes = ForumRoutes(storage: defaults)
        let discovered = "www.new.example"
        routes.mergePublished([alternate.host, discovered, discovered, "www.abc.example/path"])
        #expect(routes.pending == [discovered])
        routes.select(discovered)
        #expect(routes.site == home && !routes.hosts.contains(discovered))
        routes.mergePublished([])
        #expect(routes.directoryError && routes.pending == [discovered])
        routes.mergePublished(["www.second.example"])
        #expect(routes.pending == ["www.second.example", discovered])
        try #require(Reader.isPreview)
        await routes.approve(discovered)
        #expect(routes.hosts.contains(discovered) && routes.site == home)
        routes.select(discovered)
        routes.mode = .fixed
        let restored = ForumRoutes(storage: defaults)
        #expect(restored.site.host == discovered && restored.mode == .fixed)
        #expect(restored.pending == ["www.second.example"])
        await restored.updateDirectory()
        #expect(restored.pending == ["www.second.example"])
        await restored.connectionFailed(on: restored.site)
        #expect(restored.alternative == alternate.host && restored.site.host == discovered)
        restored.acceptFallback(alternate.host)
        #expect(restored.site == alternate && restored.pinnedHost == discovered)
        #expect(ForumRoutes(storage: defaults).site.host == discovered)
        restored.select(alternate.host)
        restored.disable(discovered)
        #expect(!restored.hosts.contains(discovered))
    }
}
