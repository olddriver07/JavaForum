import Foundation
import WebKit

// A single inert document serves text-only GETs. Interactive flows keep their own WKWebView.
final class ForumClient {
    let site: ForumSite
    private var preparing: Task<WKWebView, Error>?
    private let store: WKWebsiteDataStore
    static let preloadLimit = 512 * 1024

    init(site: ForumSite, store: WKWebsiteDataStore) {
        self.site = site
        self.store = store
    }

    func context() async throws -> WKWebView {
        if let preparing { return try await preparing.value }
        let task = Task { [site, store] in
            let config = WKWebViewConfiguration()
            config.websiteDataStore = store
            let view = WKWebView(frame: .zero, configuration: config)
            let shell = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'self'"><body id="javaforum-reader"></body>"#
            guard view.loadHTMLString(shell, baseURL: site.board) != nil else { throw ForumError.unavailable }
            for _ in 0..<150 {
                if !view.isLoading && view.url == site.board { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard view.url == site.board, !view.isLoading else { throw ForumError.unavailable }
            try await ForumParser.install(in: view)
            return view
        }
        preparing = task
        do { return try await task.value }
        catch { preparing = nil; throw error }
    }

    func reset() {
        preparing?.cancel()
        preparing = nil
    }

    func load(_ url: URL, preloading: Bool) async throws -> ForumPage {
        guard let destination = site.destination(url), destination != .search else { throw ForumError.layout }
        let view = try await context()
        try Task.checkCancellation()
        let id = UUID().uuidString
        let result: [String: Any]
        do {
            result = try await withTaskCancellationHandler {
                let result = try await view.callAsyncJavaScript(
                    "return await globalThis.readForumPage(address, identifier, limit)",
                    arguments: ["address": url.absoluteString, "identifier": id,
                                "limit": preloading ? Self.preloadLimit : 0],
                    in: nil, contentWorld: .defaultClient)
                guard let result = result as? [String: Any] else { throw ForumError.layout }
                return result
            } onCancel: {
                Task { @MainActor [weak view] in
                    view?.callAsyncJavaScript("globalThis.forumRequests?.get(identifier)?.abort()",
                                              arguments: ["identifier": id], in: nil, in: .defaultClient,
                                              completionHandler: nil)
                }
            }
        } catch {
            try Task.checkCancellation()
            reset()
            throw ForumError.layout
        }
        try Task.checkCancellation()
        switch result["error"] as? String {
        case "login": throw ForumError.loginCancelled
        case "network": throw ForumError.unavailable
        case .some: throw ForumError.layout
        default: break
        }
        guard let actual = (result["url"] as? String).flatMap(URL.init(string:)),
              site.destination(actual) == destination,
              (ForumSite.parameter("page", in: actual) ?? "1") == (ForumSite.parameter("page", in: url) ?? "1"),
              let json = result["json"] as? String else { throw ForumError.layout }
        let page = try await ForumParser.decode(json)
        guard page.kind != .login else { throw ForumError.loginCancelled }
        return try ForumParser.validate(page, at: actual, site: site)
    }
}
