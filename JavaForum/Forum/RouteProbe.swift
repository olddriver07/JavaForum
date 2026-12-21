import Foundation

nonisolated struct RouteReading: Codable, Equatable, Sendable {
    enum Page: String, Codable { case board, verification, unexpected, unreachable }
    let page: Page
    let milliseconds: Int?
    var usable: Bool { page == .board || page == .verification }

    static func evaluate(site: ForumSite, url: URL, status: Int, html: String, milliseconds: Int) -> Self {
        guard status == 200, site.trusted(url) else { return .init(page: .unexpected, milliseconds: nil) }
        if site.destination(url) == .board(.main), html.contains("threadlisttableid"), html.contains("mod=viewthread") {
            return .init(page: .board, milliseconds: milliseconds)
        }
        // Without cookies the board currently redirects to the forum login, then age verification.
        if site.isLogin(url), html.localizedCaseInsensitiveContains("JavBus"),
           (url.path == "/doc/driver-verify" && html.contains("driver-verify")) ||
            (url.path == site.login.path && html.contains("password") && html.contains("login")) {
            return .init(page: .verification, milliseconds: milliseconds)
        }
        return .init(page: .unexpected, milliseconds: nil)
    }
}

// Only the four supplied sites and sites the user approves are measured. No WebKit data is used.
nonisolated final class RouteProbe: NSObject, URLSessionTaskDelegate {
    private let site: ForumSite
    init(site: ForumSite) { self.site = site }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 9
        return config
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let target = request.url, site.trusted(target),
              site.isLogin(target) || site.destination(target) == .board(.main) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func measure() async -> RouteReading {
        let session = URLSession(configuration: Self.configuration())
        defer { session.invalidateAndCancel() }
        let start = ContinuousClock.now
        do {
            let (data, response) = try await session.data(for: URLRequest(url: site.board), delegate: self)
            guard let http = response as? HTTPURLResponse, let final = http.url else { throw URLError(.badServerResponse) }
            let elapsed = start.duration(to: .now).components
            let ms = max(1, Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
            return .evaluate(site: site, url: final, status: http.statusCode,
                             html: String(decoding: data.prefix(512_000), as: UTF8.self), milliseconds: ms)
        } catch {
            return .init(page: .unreachable, milliseconds: nil)
        }
    }
}
