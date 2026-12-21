import Foundation
import Observation
import WebKit

// Each screen has one navigator. Login stays inside WebKit's persistent website store.
@Observable
final class ForumBrowser: NSObject, WKNavigationDelegate {
    let site: ForumSite
    private let store: WKWebsiteDataStore
    @ObservationIgnored private(set) lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        return view
    }()
    private(set) var needsLogin = false
    private var requested: URL?
    private var current: WKNavigation?
    private var continuation: CheckedContinuation<ForumPage, Error>?
    private var retriedAfterLogin = false
    private var searchTerm: String?
    private var timeout: Task<Void, Never>?

    init(site: ForumSite, store: WKWebsiteDataStore = .default()) {
        self.site = site
        self.store = store
        super.init()
    }

    func load(_ url: URL, query: String? = nil) async throws -> ForumPage {
        guard site.destination(url) != nil, requested == nil else { throw ForumError.layout }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                requested = url
                searchTerm = query
                retriedAfterLogin = false
                navigate(url)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func setDeadline() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            self?.finish(.failure(ForumError.unavailable))
        }
    }

    private func navigate(_ url: URL) {
        setDeadline()
        current = webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        if current == nil { finish(.failure(ForumError.unavailable)) }
    }

    func checkLogin() {
        guard let requested else { return }
        retriedAfterLogin = true
        navigate(requested)
    }

    func cancelLogin() {
        guard needsLogin else { return }
        finish(.failure(ForumError.loginCancelled))
    }

    private func finish(_ result: Result<ForumPage, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        searchTerm = nil
        requested = nil
        current = nil
        needsLogin = false
        webView.stopLoading()
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Captcha providers can use subframes. Never present an external top-level login.
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard requested != nil, let url = action.request.url, site.trusted(url),
              url.path.hasPrefix("/forum/") || site.isLogin(url) else {
            if requested != nil && !needsLogin { finish(.failure(ForumError.unavailable)) }
            decisionHandler(.cancel)
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if needsLogin { webView.load(action.request) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        current = navigation
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let url = webView.url, site.trusted(url), requested != nil else { return }
        if site.isLogin(url) {
            timeout?.cancel()
            needsLogin = true
            retriedAfterLogin = false
        }
        Task {
            // Image hosts can be slow. Parse as soon as the HTML is ready.
            guard current === navigation, let requested, let actual = webView.url,
                  site.trusted(actual) else { return }
            do {
                let page = try await ForumParser.read(webView)
                guard current === navigation else { return }
                if page.kind == .login || site.isLogin(actual) {
                    timeout?.cancel()
                    needsLogin = true
                    retriedAfterLogin = false
                    return
                }
                if site.destination(actual) != site.destination(requested) ||
                    (ForumSite.parameter("page", in: actual) ?? "1") != (ForumSite.parameter("page", in: requested) ?? "1") {
                    if needsLogin && !retriedAfterLogin { checkLogin() }
                    else { finish(.failure(ForumError.layout)) }
                    return
                }
                if let term = searchTerm, requested == site.search, page.kind == .searchForm {
                    searchTerm = nil
                    setDeadline()
                    try await ForumParser.submitSearch(term, in: webView)
                    return
                }
                if site.destination(requested) == .search && page.kind != .results {
                    throw ForumError.searchFailed
                }
                finish(.success(try ForumParser.validate(page, at: actual, site: site)))
            } catch {
                guard current === navigation else { return }
                finish(.failure(error as? ForumError ?? .layout))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if current === navigation && (error as? URLError)?.code != .cancelled {
            finish(.failure(ForumError.unavailable))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(ForumError.unavailable))
    }
}
