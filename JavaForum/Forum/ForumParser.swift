import Foundation
import WebKit

enum ForumError: LocalizedError {
    case layout, loginCancelled, unavailable, searchFailed, favoriteUnconfirmed
    var errorDescription: String? {
        switch self {
        case .favoriteUnconfirmed: "未能从论坛确认收藏状态，请刷新「我的收藏」查看。"
        case .searchFailed: "论坛未返回搜索结果。请稍后重试，或换一个关键词。"
        case .layout: "没有识别到论坛内容。页面结构可能已变化，或当前账号没有访问权限。"
        case .loginCancelled: "需要登录后才能继续浏览。"
        case .unavailable: "暂时无法连接论坛，请检查网络后重试。"
        }
    }
}

enum ForumParser {
    private static let script = Bundle.main.url(forResource: "ParseForum", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    private static let resources = Bundle.main.url(forResource: "ResourceLinks", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    static func install(in view: WKWebView) async throws {
        guard let resources, let script,
              let url = Bundle.main.url(forResource: "ReadPage", withExtension: "js"),
              let loader = try? String(contentsOf: url, encoding: .utf8) else { throw ForumError.layout }
        let code = """
        \(resources)
        function parseDocument(document, location) { return (\(script)); }
        \(loader)
        globalThis.readForumPage = readPage;
        return true;
        """
        _ = try await view.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    @concurrent static func decode(_ json: String) async throws -> ForumPage {
        guard let page = try? JSONDecoder().decode(ForumPage.self, from: Data(json.utf8)) else {
            throw ForumError.layout
        }
        return page
    }

    static func read(_ webView: WKWebView) async throws -> ForumPage {
        guard let script, let resources else { throw ForumError.layout }
        let code = """
        if (document.readyState === 'loading') {
            await new Promise(resolve => document.addEventListener('DOMContentLoaded', resolve, {once:true}));
        }
        \(resources)
        return (\(script))
        """
        let json: String? = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(code, arguments: [:], in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? String })
            }
        }
        guard let json else { throw ForumError.layout }
        return try await decode(json)
    }

    static func submitSearch(_ query: String, in webView: WKWebView) async throws {
        // Leave Discuz's POST target, form tokens, encoding and default options in the page.
        let script = """
        const input = document.querySelector('form.searchform #scform_srchtxt');
        const button = document.querySelector('form.searchform #scform_submit');
        if (!input || !button || !input.form || input.form !== button.form ||
            new URL(input.form.action).origin !== location.origin) return false;
        input.form.target = '_self';
        input.value = query;
        button.click();
        return true;
        """
        let submitted: Bool = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(script, arguments: ["query": query], in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? Bool == true })
            }
        }
        guard submitted else { throw ForumError.searchFailed }
    }

    static func validate(_ result: ForumPage, at url: URL, site: ForumSite = .primary) throws -> ForumPage {
        var page = result
        switch (site.destination(url), page.kind) {
        case (.board, .board), (.favorites, .favorites), (.search, .results), (.authorTopics, .authorTopics):
            var seen = Set<String>()
            page.topics = page.topics.filter {
                site.destination($0.url) == .topic($0.id) && seen.insert($0.id).inserted
            }
            if page.kind == .board {
                if page.topics.isEmpty && page.boardMenu?.empty != true { throw ForumError.layout }
                if var menu = page.boardMenu {
                    func valid(_ item: BoardMenu.Choice) -> Bool {
                        site.destination(item.url) == site.destination(url) && site.boardFilters(item.url) != nil
                            && ForumSite.parameter("page", in: item.url) == nil
                    }
                    menu.category = menu.category.filter(valid)
                    menu.special = menu.special.filter(valid)
                    menu.time = menu.time.filter(valid)
                    menu.order = menu.order.filter(valid)
                    menu.quick = menu.quick.filter(valid)
                    page.boardMenu = menu
                }
            }
        case (.topic, .thread):
            guard !page.posts.isEmpty, page.posts.contains(where: { !$0.blocks.isEmpty || !$0.comments.isEmpty }) else {
                throw ForumError.layout
            }
        default:
            throw ForumError.layout
        }
        page.next = site.nextPage(page.next, after: url)
        return page
    }
}
