import Foundation
import Testing
import WebKit
import UIKit
@testable import JavaForum

@MainActor
struct JavaForumTests {
    // Match the measured tag hierarchy with synthetic values. Never load a remote resource.
    private func document(_ html: String, base: URL? = nil) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        let head = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">"#
        view.loadHTMLString(head + html, baseURL: base ?? ForumSite.primary.board)
        for _ in 0..<200 {
            if !view.isLoading && view.url != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!view.isLoading)
        return view
    }

    private func parse(_ html: String, base: URL? = nil) async throws -> ForumPage {
        try await ForumParser.read(document(html, base: base))
    }

    private func row(id: Int, pinned: Bool = false) -> String {
        """
        <tbody id="\(pinned ? "stickthread" : "normalthread")_\(id)"><tr><th>
        <div class="post_infolist_tit">
         <a class="showcontent y">忽略</a><em><a href="?mod=forumdisplay&fid=2">分类</a></em>
         <a class="\(pinned ? "displayorder_1" : "s")" href="forum.php?mod=viewthread&amp;tid=\(id)&amp;extra=page%3D1">主题 \(id)</a>
         <img src="https://icons.example.org/icon.gif" title="图标">
         <a href="forum.php?mod=viewthread&tid=\(id)"><img src="https://images.example.org/test.jpg"></a>
         <span class="tps"><a href="forum.php?mod=viewthread&tid=\(id)&page=2">2</a></span>
        </div>
        <div class="post_infolist_other"><div class="z">
          <span class="author"><a href="home.php?mod=space&uid=17">甲</a></span>
          <span class="dateline"><span title="2026-08-12 09:15">昨天</span></span></div>
          <div class="z nums"><span class="views">500</span><span class="reply">12</span></div>
          <span class="time y">乙</span>
        </div></th></tr></tbody>
        """
    }

    @Test func documentOrderPinnedRowsAndNextLink() async throws {
        let html = """
        <table id="threadlisttableid">
        \(row(id: 22, pinned: true))
        <tbody id="separatorline"><tr><td>分隔</td></tr></tbody>
        \(row(id: 3))\(row(id: 17))
        </table>
        <div class="pg"><a class="nxt" href="forum.php?mod=forumdisplay&amp;fid=2&amp;page=2">下页</a></div>
        """
        let page = try ForumParser.validate(try await parse(html), at: ForumSite.primary.board)
        #expect(page.topics.map(\.id) == ["22", "3", "17"])
        let topic = try #require(page.topics.first)
        #expect(topic.title == "主题 22" && topic.pinned)
        #expect(topic.author == "甲")
        #expect(topic.date == "2026-08-12 09:15")
        #expect(topic.replies == "12")
        #expect(topic.images.map(\.absoluteString) == ["https://images.example.org/test.jpg"])
        #expect(page.next?.absoluteString == ForumSite.primary.board.absoluteString + "&page=2")
        var merged = page
        let second = try await parse("<table id='threadlisttableid'>" + row(id: 22, pinned: true) + row(id: 2) + "</table>")
        merged.append(second)
        #expect(merged.topics.map(\.id) == ["22", "3", "17", "2"])
        #expect(merged.next == nil)
    }

    @Test func boardControlsFollowSiteLinksAndRejectUnrelatedActions() async throws {
        let site = ForumSite.primary
        let base = site.boardURL(.second)
        let url = try #require(URL(string: base.absoluteString + "&filter=author&orderby=dateline&typeid=4"))
        let path = "forum.php?mod=forumdisplay&fid=36"
        let html = """
        <ul id="thread_types">
        <li><a href="\(path)">全部</a></li>
        <li class="xw1 a"><a href="\(path)"><font>带带我</font><span class="xg1 num">65018</span></a></li>
        <li><a href="\(path)&filter=typeid&typeid=5&orderby=dateline">已上车<span class="num">42</span></a></li>
        <li><a href="forum.php?mod=forumdisplay&fid=2">异板块</a></li>
        <li><a href="https://example.invalid/forum/\(path)">外站</a></li></ul>
        <div id="threadlist"><div class="tf"><div class="y">
        <a href="\(path)&filter=lastpost&orderby=lastpost&typeid=4">最新</a>
        <a href="\(path)&filter=heat&orderby=heats">熱門</a>
        <a href="\(path)&filter=hot">熱帖</a>
        <a href="\(path)&filter=digest&digest=1&orderby=dateline&typeid=4">精華</a>
        <a id="atarget">新窗</a></div></div>
        <table id="threadlisttableid">\(row(id: 31))\(row(id: 7))</table></div>
        <div id="filter_special_menu"><ul><li><a href="\(path)">全部主題</a></li></ul></div>
        <div id="filter_orderby_menu"><ul>
        <li><a href="\(path)">默認排序</a></li>
        <li><a href="\(path)&filter=author&orderby=dateline&typeid=4">發帖時間</a></li>
        <li><a href="\(path)&action=delete">未知操作</a></li></ul></div>
        <div id="filter_time_menu"><a href="\(path)&orderby=dateline&filter=dateline&orderby=dateline&typeid=4">全部時間</a>
        <a href="\(path)&orderby=dateline&filter=dateline&dateline=86400&orderby=dateline&typeid=4">一天</a></div>
        <div class="pg"><a class="nxt" href="\(path)&orderby=dateline&typeid=4&filter=author&orderby=dateline&typeid=4&page=2">下一頁</a></div>
        """
        let page = try ForumParser.validate(try await parse(html, base: url), at: url)
        let menu = try #require(page.boardMenu)
        #expect(menu.category.map(\.name) == ["全部", "带带我", "已上车"])
        #expect(menu.category.filter(\.selected).map(\.name) == ["带带我"])
        #expect(menu.order.map(\.name) == ["默認排序", "發帖時間"])
        #expect(menu.order.filter(\.selected).map(\.name) == ["發帖時間"])
        #expect(menu.time.count == 2 && menu.time.first?.selected == true)
        #expect(menu.special.count == 1)
        #expect(menu.quick.map(\.name) == ["最新", "熱門", "熱帖", "精華"])
        #expect(menu.quick[1].url.absoluteString == base.absoluteString + "&filter=heat&orderby=heats")
        #expect(page.topics.map(\.id) == ["31", "7"])
        let next = try #require(page.next)
        #expect(site.boardFilters(next) == site.boardFilters(url))
        #expect(site.nextPage(next, after: base) == nil)
        #expect(site.nextPage(next.appending(queryItems: [.init(name:"typeid", value:"5")]), after: url) == nil)
    }

    @Test func emptyFilteredBoardIsRecognizedOnlyWithWebsiteEmptyMarker() async throws {
        let url = ForumSite.primary.board.appending(queryItems: [.init(name: "filter", value: "hot")])
        let html = """
        <table id="threadlisttableid"><tbody class="bw0_all"><tr><th><p class="emp">空</p></th></tr></tbody></table>
        """
        let page = try ForumParser.validate(try await parse(html, base: url), at: url)
        #expect(page.kind == .board && page.topics.isEmpty && page.next == nil)
        let unknown = try await parse("<table id='threadlisttableid'></table>", base: url)
        #expect(throws: ForumError.layout) { try ForumParser.validate(unknown, at: url) }
    }

    @Test func postAndRepliesPreserveTextImageOrderAndOwnerIdentity() async throws {
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=17"))
        let html = """
        <div id="postlist">
         <div class="nthread_info"><h1><span id="thread_subject">标题<small>复制链接</small></span></h1>
         <div class="nthread_other"><div class="authi"><a class="au mr10" href="home.php?mod=space&uid=8">甲</a>
         <span class="mr10">发表于 2026-08-12</span></div></div></div>
         <div id="post_30" class="nthread_postbox nthread_firstpostbox">
          <table><tr><td class="t_f" id="postmessage_30">第一行<br>第二行
          <img class="zoom" src="https://images.example.org/a.jpg"><strong>后文</strong>
          <script>hidden()</script><img src="javascript:bad()">
          <div class="quote"><blockquote>引文</blockquote></div></td></tr></table>
          <div class="sign">签名</div>
         </div>
         \(reply(id: 31, uid: 9))
         \(reply(id: 32, uid: 8))
        </div>
        <div class="pg"><a class="nxt" href="forum.php?mod=viewthread&tid=17&page=2">下页</a></div>
        """
        let page = try ForumParser.validate(try await parse(html, base: url), at: url)
        #expect(page.title == "标题")
        #expect(page.next != nil)
        #expect(page.posts.map(\.id) == ["30","31","32"])
        let owner = try #require(page.posts.first)
        #expect(owner.author == "甲" && owner.date == "2026-08-12")
        #expect(owner.blocks.map { $0.text ?? $0.image?.absoluteString ?? "" } ==
                ["第一行\n第二行","https://images.example.org/a.jpg","后文","引文"])
        #expect(owner.blocks.last?.quote == true)
        #expect(page.posts.last?.date == "2026-08-13")
        #expect(page.posts.last?.floor == "3")
        #expect(page.posts.filter { $0.isBy(owner) }.map(\.id) == ["30", "32"])
    }

    private func reply(id: Int, uid: Int) -> String {
        """
        <div class="nthread_postbox" id="post_\(id)">
        <div class="pi"><strong><a id="postnum\(id)"><em>\(id - 29)</em></a></strong>
        <div class="pti"><div class="authi"><a class="xw1" href="home.php?mod=space&uid=\(uid)">甲</a>
        <em id="authorposton\(id)"><span title="2026-08-13">今天</span></em></div></div></div>
        <table><tr><td class="t_f" id="postmessage_\(id)">回复</td></tr></table></div>
        """
    }

    @Test func loginAndLayoutChangeAreDistinct() async throws {
        let login = try await parse("<form><input type='password'><input name='cookietime'></form>")
        #expect(login.kind == .login && login.posts.isEmpty)
        let ageURL = try #require(URL(string: "https://www.javbus.com/doc/driver-verify"))
        #expect(ForumSite.primary.isLogin(ageURL) && ForumSite.primary.isLogin(ForumSite.primary.login))
        let unknown = try await parse("<p>访问受限</p>")
        #expect(unknown.kind == .unknown)
        #expect(throws: ForumError.self) { try ForumParser.validate(unknown, at: ForumSite.primary.board) }
    }

    @Test func paginationCannotChangeForumThreadOrOrigin() throws {
        for string in ["?mod=forumdisplay&fid=3&page=2","?mod=forumdisplay&fid=2&page=1",
                       "?mod=viewthread&tid=1&page=2","?mod=forumdisplay&fid=2&fid=7&page=2",
                       "https://example.org/forum/forum.php?mod=forumdisplay&fid=2&page=2"] {
            let url = try #require(URL(string: string, relativeTo: ForumSite.primary.board)?.absoluteURL)
            #expect(ForumSite.primary.nextPage(url, after: ForumSite.primary.board) == nil)
        }
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=10"))
        let other = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=11&page=2"))
        #expect(ForumSite.primary.nextPage(other, after: url) == nil)
    }

    @Test func imageRequestsDoNotCarryTheForumSession() throws {
        let url = try #require(URL(string: "https://images.example.org/test.jpg"))
        let request = Images.request(url)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://www.javbus.com/")
        #expect(Images.session.configuration.httpCookieStorage == nil)
        #expect(Images.session.configuration.urlCredentialStorage == nil)
    }

    @Test func favoritesKeepOnlyVisibleThreadLinksInOrder() async throws {
        let html = """
        <form id="delform"><ul id="favorite_ul">
        <li id="fav_92"><a href="home.php?mod=spacecp">删除</a>
        <a href="forum.php?mod=viewthread&tid=11">收藏的文章</a>
        <span class="xg1"><span title="2026-08-15">昨天</span></span></li>
        <li id="fav_91"><a href="forum.php?mod=viewthread&tid=7">第二篇</a><span>2026-08-10</span></li>
        </ul></form>
        """
        let page = try ForumParser.validate(try await parse(html, base: ForumSite.primary.favorites), at: ForumSite.primary.favorites)
        #expect(page.topics.map(\.id) == ["11", "7"])
        #expect(page.topics.first?.date == "2026-08-15")
        #expect(page.topics.first?.title == "收藏的文章")
        #expect(page.kind == .favorites)
    }

    private let searchForm = """
        <form class="searchform" action="search.php?mod=forum" method="post">
        <input type="text" id="scform_srchtxt"><button type="button" id="scform_submit">搜索</button>
        </form>
        """

    @Test func searchUsesOriginalFormAndHandlesQuotedKeywords() async throws {
        let view = try await document(searchForm, base: ForumSite.primary.search)
        let form = try await ForumParser.read(view)
        #expect(form.kind == .searchForm)
        _ = try await view.evaluateJavaScript("""
        document.querySelector('#scform_submit').addEventListener('click', () => {
            document.title = document.querySelector('#scform_srchtxt').value;
        }); true
        """)
        let query = "海岸 & 'abc' + 旅行"
        try await ForumParser.submitSearch(query, in: view)
        let received = try await view.evaluateJavaScript("document.title") as? String
        #expect(received == query)
    }

    @Test func searchResultKeepsHighlightAndRequiresMatchingSearchID() async throws {
        let url = try #require(URL(string: ForumSite.primary.search.absoluteString + "&searchid=10"))
        let html = searchForm + """
        <div id="threadlist" class="slst"><ul><li class="pbw">
        <h3><a href="forum.php?mod=viewthread&tid=80">海岸<strong><font>旅行</font></strong></a></h3>
        <p><span>2026-08-12</span><span><a href="home.php?mod=space&uid=8">甲</a></span>
        <span><a href="forum.php?mod=forumdisplay&fid=2">板块</a></span></p>
        </li></ul></div>
        <div class="pg"><a href="search.php?mod=forum&searchid=10&page=2" class="nxt">下页</a></div>
        """
        let page = try ForumParser.validate(try await parse(html, base: url), at: url)
        let topic = try #require(page.topics.first)
        #expect(topic.title == "海岸旅行")
        #expect(topic.section == "板块" && topic.author == "甲")
        #expect(page.next != nil)
        let wrong = URL(string: ForumSite.primary.search.absoluteString + "&searchid=11&page=2")
        #expect(ForumSite.primary.nextPage(wrong, after: url) == nil)
    }

    private func resourcePage(_ contents: [String]) async throws -> ForumPage {
        let boxes = contents.enumerated().map { index, body in
            """
            <div class="nthread_postbox \(index == 0 ? "nthread_firstpostbox" : "")" id="post_\(index + 1)">
            <table><tr><td id="postmessage_\(index + 1)" class="t_f">\(body)</td></tr></table>
            </div>
            """
        }.joined()
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=22"))
        let page = try await parse("<div id='postlist'>\(boxes)</div>", base: url)
        return try ForumParser.validate(page, at: url)
    }

    @Test func linkOnlyPostPreservesMagnetTrackersThunderAndEd2k() async throws {
        let magnet = "magnet:?xt=urn:btih:0000000000000000000000000000000000000000&dn=My%20Trip&tr=udp%3A%2F%2Fexample.invalid"
        let thunder = "thunder://QUF4eHhaWg=="
        let ed2k = "ed2k://|file|第 01 集 [测试].mkv|123|00000000000000000000000000000000|/"
        let page = try await resourcePage(["\(magnet.replacingOccurrences(of: "&", with: "&amp;"))<br>\(thunder)<br>\(ed2k)"])
        let post = try #require(page.posts.first)
        #expect(post.resources.map(\.kind) == [.magnet, .thunder, .ed2k])
        #expect(post.resources.map(\.copyText) == [magnet, thunder, ed2k])
        #expect(post.resources.first?.displayName == "My Trip")
        #expect(post.resources.last?.displayName == "第 01 集 [测试].mkv")
        #expect(post.blocks.first?.runs?.first?.resource?.address == magnet)
    }

    @Test func cloudCodesStayWithTheirLinksAndFloors() async throws {
        let html = """
        <a href="https://pan.baidu.com/s/sampleA?from=demo&amp;pwd=aB12">下载</a> 提取码：另见说明<br>
        https://115cdn.com/s/SampleB<br>访问碼：<b>9cZ2</b><br>
        <a href="https://pan.xunlei.com/s/SampleC">https://pan.xunlei.com/s/...</a> 提取码：r8Fu<br>
        https://pan.baidu.com/s/sampleD
        """
        let page = try await resourcePage([html, """
        <p>提取码：xY2Z</p><p><a href="https://115.com/s/sampleE">网盘地址</a></p>
        <p>https://anxia.com/s/demo?password=5vZu</p>
        """])
        let first = try #require(page.posts.first)
        let reply = try #require(page.posts.last)
        #expect(first.resources.map(\.kind) == [.baidu, .drive115, .xunlei, .baidu])
        #expect(first.resources.map(\.code) == ["aB12", "9cZ2", "r8Fu", nil])
        #expect(first.resources.first?.copyText == "https://pan.baidu.com/s/sampleA?from=demo&pwd=aB12\n提取码：aB12")
        #expect(reply.resources.map(\.code) == ["xY2Z", "5vZu"])
    }

    @Test func duplicateOccurrencesAndIgnoredResources() async throws {
        let page = try await resourcePage(["""
        <a href="https://pan.baidu.com/s/example">点此获取</a><br>
        pan.baidu.com/s/example 提取码: 9Xyz<br>
        <span hidden>thunder://QUF4eHhaWg==</span>
        https://pan.baidu.com.example.invalid/s/fake<br>
        https://pan.baidu.com/  普通首页<br>
        <script>https://115.com/s/dummy</script>
        """, """
        https://115.com/s/test 解压密码：8888<br>
        <blockquote>提取码：n0pE</blockquote>
        <span>https://pan.quark.cn/s/sample</span> 提取码：9uZz<br>
        https://www.alipan.com/s/example
        """])
        let first = try #require(page.posts.first)
        #expect(first.resources.count == 2)
        #expect(first.resources.first?.code == nil)
        #expect(first.resources.last?.code == "9Xyz")
        #expect(first.blocks.first?.text?.contains("点此获取") == true)
        let last = try #require(page.posts.last)
        #expect(last.resources.map(\.kind) == [.drive115, .quark, .ali])
        #expect(last.resources.map(\.code) == [nil, "9uZz", nil])
    }

    @Test func adjacentCodePrefixesAndStyledText() async throws {
        let page = try await resourcePage(["""
        提取码：Ac12 <a href="https://pan.baidu.com/s/demo1">分享一</a><br>
        提取码：Bc23 https://115.com/s/demo2<br>
        <a href="https://pan.xunlei.com/s/demo3">https://pan.xunlei.com/s/... 提取码：Cc34</a><br>
        <p>https://pan.baidu.com/share/init?surl=demo4</p>
        <p>提取<strong>码</strong>：Dc45</p>
        """])
        let post = try #require(page.posts.first)
        #expect(post.resources.map(\.code) == ["Ac12", "Bc23", "Cc34", "Dc45"])
    }

    @Test func codeOnNextShareLineDoesNotLeakBackAndSplitLabelsWork() async throws {
        let page = try await resourcePage(["""
        https://pan.baidu.com/s/withoutCode<br>
        訪問碼：Bc23 <a href="https://115.com/s/withCode">地址</a><br>
        https://pan.xunlei.com/s/demo3 提取码：<br>zZ98<br>
        https://pan.baidu.com/s/demo4<br>  <br>提取码：AC32
        """])
        let post = try #require(page.posts.first)
        #expect(post.resources.map(\.code) == [nil, "Bc23", "zZ98", "AC32"])
    }

    @Test func linksStopAtQuoteBoundaries() async throws {
        let magnet = "magnet:?xt=urn:btih:0000000000000000000000000000000000000000"
        let page = try await resourcePage(["\(magnet)<blockquote>原文</blockquote>补充说明",
                                           "https://115.com/s/demo<blockquote>提取码 ABCD</blockquote>"])
        #expect(page.posts.first?.resources.first?.copyText == magnet)
        #expect(page.posts.last?.resources.first?.copyText == "https://115.com/s/demo")
    }

    @Test func localClipboardContainsFullText() throws {
        let clipboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: clipboard.name) }
        let address = "https://pan.baidu.com/s/sampleName?from=demo&lang=zh"
        let item = ResourceLink(kind: .baidu, address: address, code: "Ab12")
        ResourceClipboard.write(item.copyText, to: clipboard)
        #expect(clipboard.string == address + "\n提取码：Ab12")
        let magnet = "magnet:?xt=urn:btih:0000000000000000000000000000000000000000&dn=Trip.zip&tr=udp%3A%2F%2Fexample.invalid"
        ResourceClipboard.write(magnet, to: clipboard)
        #expect(clipboard.string == magnet)
    }

    @Test func inlineResourcesAndFormattingStayInDocumentOrder() async throws {
        let page = try await resourcePage(["""
        <font color="#cc1122" size=4>甲版</font> <a href="https://pan.baidu.com/s/repeated">下载</a> 提取码：AB12<br>
        <strong>乙版</strong><img src="https://images.example.org/b.jpg"><i>大图</i> https://pan.baidu.com/s/repeated 提取码：CD34
        <p style="text-align:center"><u>附注</u><s>旧版本</s></p>
        """])
        let post = try #require(page.posts.first)
        let first = try #require(post.blocks.first?.runs)
        #expect(first.first?.color == 0xcc1122)
        #expect(first.first?.scale == 1.17)
        #expect(first.first(where: { $0.resource != nil })?.text == "下载")
        #expect(first.last?.text == "乙版" && first.last?.bold == true)
        #expect(post.blocks[1].image?.lastPathComponent == "b.jpg")
        #expect(post.blocks[2].runs?.first?.italic == true)
        #expect(post.blocks.last?.alignment == "center")
        #expect(post.blocks.last?.runs?.first?.underline == true)
        #expect(post.blocks.last?.runs?.last?.strike == true)
        #expect(post.resources.map(\.code) == ["AB12", "CD34"])
    }

    @Test func imageLinksKeepPreviewAndCopyAtTheSameLocation() async throws {
        let page = try await resourcePage(["""
        原版<a href="https://115.com/s/sample"><img src="https://images.example.org/first.jpg"></a> 提取码：AC32
        <a href="https://images.example.org/full.jpg"><img src="https://images.example.org/second.jpg"></a>
        <strong>精简版</strong> https://115.com/s/sample 访问码 BC45
        """])
        let post = try #require(page.posts.first)
        #expect(post.blocks.map { $0.image?.lastPathComponent ?? $0.text } ==
                ["原版", "first.jpg", " 提取码：AC32", "second.jpg", " 精简版 https://115.com/s/sample 访问码 BC45"])
        #expect(post.blocks.last?.runs?.first?.link?.lastPathComponent == "full.jpg")
        #expect(post.resources.map(\.code) == ["AC32", "BC45"])
        #expect(post.resources.first?.caption("") == "115 网盘")
    }

    @Test func commentsBelongToTheirFloorAndDoNotHijackPagination() async throws {
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=23"))
        let html = """
        <div id="postlist">
        <div class="nthread_postbox nthread_firstpostbox" id="post_30">
          <table><tr><td class="t_f" id="postmessage_30">主帖</td></tr></table>
          <div id="comment_30" class="cm">
            <div class="pstl"><div class="psta"><a><img src="avatar.jpg"></a><a class="xi2 xw1">小舟</a></div>
            <div class="psti">这里是<strong>点评</strong>。<span class="xg1"><span title="2026-08-10 09:15">昨天</span></span></div></div>
            <div class="pstl"><div class="psta"><a>甲</a></div>
            <div class="psti">补充 https://115.com/s/sample 提取码：tEsT</div></div>
            <div class="pg"><a class="nxt" href="forum.php?mod=misc&page=2">更多点评</a></div>
          </div>
        </div>
        \(reply(id: 31, uid: 8))
        </div>
        <div class="pg"><a class="nxt" href="forum.php?mod=viewthread&tid=23&page=2">下页</a></div>
        """
        let page = try ForumParser.validate(try await parse(html, base: url), at: url)
        let note = try #require(page.posts.first?.comments.first)
        #expect(note.author == "小舟" && note.date == "2026-08-10 09:15")
        #expect(note.blocks.first?.text == "这里是点评。")
        #expect(note.blocks.first?.runs?[1].bold == true)
        #expect(page.posts.first?.comments.count == 2)
        #expect(page.posts.first?.comments.last?.blocks.first?.runs?[1].resource?.code == "tEsT")
        #expect(page.posts.first?.moreComments == true)
        #expect(page.posts.last?.comments.isEmpty == true)
        let next = try #require(page.next)
        #expect(ForumSite.parameter("page", in: next) == "2")
    }

    @Test func authorTabPreservesThreadsAndLastReplyTime() async throws {
        let url = try #require(ForumSite.primary.authorTopics("23"))
        let next = "home.php?mod=space&uid=23&do=thread&view=me&type=thread&order=dateline&from=space&page=2"
        func page(_ rows: String, uid: String = "23") async throws -> ForumPage {
            let html = """
            <div id="ct"><div class="bm_c">
            <p class="tbmu"><a class="a" href="home.php?mod=space&uid=\(uid)&do=thread&view=me&from=space&type=thread">主题</a>
            <a href="home.php?mod=space&uid=23&do=thread&view=me&from=space&type=reply">回复</a></p>
            <div class="tl"><form id="delform"><table>
            <tr class="th"><th>主题</th></tr>\(rows)</table></form></div>
            <div class="pg"><a href="\(next)" class="nxt">下一页</a></div></div></div>
            """
            return try await parse(html, base: url)
        }
        let rows = """
        <tr><td class="icn"><a href="forum.php?mod=viewthread&tid=21&highlight="><img src="test.png"></a></td>
        <th><a href="forum.php?mod=viewthread&tid=21">第一篇</a>
        <span class="tps"><a href="forum.php?mod=viewthread&tid=21&page=2">2</a></span></th>
        <td><a href="forum.php?mod=forumdisplay&fid=2">摄影</a></td>
        <td class="num"><a href="forum.php?mod=viewthread&tid=21">22</a><em>500</em></td>
        <td class="by"><cite><a href="home.php?mod=space&username=other">其他人</a></cite>
        <em><a href="forum.php?mod=redirect&tid=21"><span title="2026-08-10 09:15">昨天</span></a></em></td></tr>
        <tr><th><a href="forum.php?mod=viewthread&tid=6">第二篇</a></th></tr>
        """
        let result = try ForumParser.validate(try await page(rows), at: url)
        #expect(result.kind == .authorTopics)
        #expect(result.topics.map(\.id) == ["21", "6"])
        let first = try #require(result.topics.first)
        #expect(first.title == "第一篇" && first.section == "摄影" && first.date == "2026-08-10 09:15")
        #expect(first.author.isEmpty && first.replies == "22")
        #expect(ForumSite.parameter("page", in: first.url) == nil)
        #expect(result.next != nil)
        let empty = try await page("<tr><td><p class='emp'>空</p></td></tr>")
        #expect(empty.kind == .authorTopics && empty.topics.isEmpty)
        let wrong = try await page(rows, uid: "44")
        #expect(wrong.kind == .unknown)
        for invalid in [next + "&uid=2", next.replacingOccurrences(of: "uid=23", with: "uid=42"),
                        next.replacingOccurrences(of: "type=thread", with: "type=reply")] {
            #expect(ForumSite.primary.nextPage(URL(string: invalid, relativeTo: url)?.absoluteURL, after: url) == nil)
        }
        #expect(ForumSite.primary.authorTopics("0") == nil && ForumSite.primary.authorTopics("23&action=bad") == nil)
    }

    @Test func avatarsFollowUserIDsAndStayOutOfBodyImages() async throws {
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=17"))
        func avatar(_ id: Int) -> String {
            """
            <div class="avatar"><a class="avtm" href="home.php?mod=space&uid=\(id)">
            <img src="https://images.example.org/\(id).jpg"></a></div>
            """
        }
        func withAvatar(_ id: Int, _ uid: Int, _ imageID: Int) -> String {
            reply(id: id, uid: uid).replacingOccurrences(of: "<div class=\"pi\">",
                with: "<div class='favatar'>\(avatar(imageID))</div><div class='pi'>")
        }
        let html = """
        <div id="postlist"><div class="nthread_info"><div class="nthread_other"><div class="authi">
        <a class="au" href="home.php?mod=space&uid=7">甲</a></div></div></div>
        <div class="nthread_postbox nthread_firstpostbox" id="post_30">
        <table><tr><td class="t_f" id="postmessage_30">主帖</td></tr></table></div>
        \(withAvatar(31, 9, 9))\(withAvatar(32, 5, 6))</div>
        <div class="viewthread_authorinfo">\(avatar(7))</div>
        """
        let result = try await parse(html, base: url)
        #expect(result.posts.map(\.authorID) == ["7", "9", "5"])
        #expect(result.posts.map { $0.avatar?.lastPathComponent } == ["7.jpg", "9.jpg", nil])
        #expect(result.posts.flatMap(\.blocks).allSatisfy { $0.image == nil })
        let board = row(id: 15).replacingOccurrences(of: "<tr><th>", with: "<tr><th><div class='post_avatar'>\(avatar(17))</div>")
        let list = try await parse("<table id='threadlisttableid'>\(board)</table>")
        #expect(list.topics.first?.authorID == "17" && list.topics.first?.avatar?.lastPathComponent == "17.jpg")
        #expect(list.topics.first?.images.count == 1)
    }

    @Test func webLinksUseRealDestinationsAndStayInline() async throws {
        let page = try await resourcePage(["""
            <a href="https://example.org/path?a=1&amp;b=2"><strong>原文</strong></a><br>
            <a href="forum.php?mod=viewthread&amp;tid=78">另一篇</a>（https://example.org/a_(b)）。<br>
            <a href="javascript:void(0)">操作</a> <a href="data:text/html,test">内联内容</a>
            <a href="https://bad:pass@example.org/path">无效</a>
            <a href="https://example.org/photo"><img src="https://example.org/preview.jpg"></a>
            """, """
            www.example.org/p1，http://example.net/<i>p2</i>?n=a%20b。https://example.org/中文。<br>
            https://pan.baidu.com/s/demo 提取码：fR7z
            """])
        let links = page.posts.flatMap(\.blocks).flatMap { $0.runs ?? [] }.compactMap(\.link)
        #expect(links.map(\.absoluteString) == [
            "https://example.org/path?a=1&b=2", "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=78",
            "https://example.org/a_(b)", "https://example.org/photo", "https://www.example.org/p1", "http://example.net/p2?n=a%20b",
            "https://example.org/%E4%B8%AD%E6%96%87"
        ])
        let label = try #require(page.posts.first?.blocks.first?.runs?.first)
        #expect(label.bold == true && label.text == "原文")
        #expect(page.posts.last?.resources.first?.code == "fR7z")
    }

    @Test func serverFavoritesAreVerifiedAndRemoveOnlyTheSelectedRow() async throws {
        let url = try #require(URL(string: "https://www.javbus.com/forum/forum.php?mod=viewthread&tid=22"))
        let topic = Topic(id: "22", url: url, title: "测试", author: "", date: "", replies: "", pinned: false)
        let view = try await document("""
        <div id="postlist"><div id="p_btn">
        <a id="k_favorite" href="home.php?mod=spacecp&ac=favorite&type=thread&id=22">收藏</a>
        </div></div>
        """, base: url)
        // Only this private content world is modified. The test never reaches the network.
        let stub = #"""
        window.mock = { saved: false, additions: 0, removals: 0, reject: false };
        window.fetch = async (address, opts) => {
            const url = new URL(address);
            const respond = html => ({url: address, ok: true, text: async () => html});
            const base = 'home.php?mod=spacecp&ac=favorite';
            if (url.searchParams.get('do') === 'favorite') {
                const row = (fav, tid) => '<li id="fav_' + fav + '"><a id="a_delete_' + fav + '" href="' + base +
                    '&op=delete&favid=' + fav + '">删除</a><input type=checkbox name="favorite[]" checked value="' +
                    fav + '"><a href="forum.php?mod=viewthread&tid=' + tid + '">测试</a></li>';
                return respond('<form id="delform" method="post" action="' + base + '&op=delete&type=all&checkall=1">' +
                    '<ul id="favorite_ul">' + row(51,11) + (mock.saved ? row(52,22) : '') + '</ul>' +
                    '<input name="chkall" type="checkbox" checked><button name="delsubmit" value="yes">取消</button></form>');
            }
            if (url.searchParams.get('op') === 'delete') {
                if (opts.method !== 'POST' || opts.body.getAll('favorite[]').join(',') !== '52' ||
                    opts.body.has('chkall') || opts.body.get('delsubmit') !== 'yes') throw Error();
                mock.removals++; mock.saved = false;
            } else if (url.searchParams.get('id') === '22') {
                if (opts.method !== 'POST') return respond('<form action="' + base +
                    '&type=thread&id=22" method="post"><button name="submit" value="yes">确定</button></form>');
                if (opts.body.get('submit') !== 'yes') throw Error();
                mock.additions++; mock.saved = !mock.reject;
            } else throw Error();
            return respond('ok');
        };
        return true;
        """#
        try await install(stub, in: view)
        let initial = try await Favorites.submit(.status, topic: topic, in: view)
        let added = try await Favorites.submit(.add, topic: topic, in: view)
        let removed = try await Favorites.submit(.remove, topic: topic, in: view)
        #expect(!initial && added && !removed)
        try await install("if (mock.additions !== 1 || mock.removals !== 1) throw Error(); mock.reject = true; return true;", in: view)
        await #expect(throws: ForumError.favoriteUnconfirmed) {
            try await Favorites.submit(.add, topic: topic, in: view)
        }
        try await install("document.querySelector('#k_favorite').href='https://example.org/home.php?mod=spacecp&ac=favorite&type=thread&id=22'; return true;", in: view)
        await #expect(throws: ForumError.favoriteUnconfirmed) {
            try await Favorites.submit(.add, topic: topic, in: view)
        }
    }

    private func install(_ script: String, in webView: WKWebView) async throws {
        let _: Bool = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? Bool == true })
            }
        }
    }
}

private extension Post.Block {
    var text: String? { runs?.map(\.text).joined() }
}

private extension Post {
    var resources: [ResourceLink] { blocks.flatMap { $0.runs ?? [] }.compactMap(\.resource) }
}
