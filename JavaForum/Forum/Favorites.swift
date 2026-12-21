import Foundation
import WebKit
import Observation

@Observable
final class Favorites {
    let site: ForumSite
    init(site: ForumSite) { self.site = site }

    enum Operation: String { case status, add, remove }
    private(set) var revision = 0
    private static let script = Bundle.main.url(forResource: "Favorite", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    #if DEBUG
    private var sampleIDs: Set<String> = ["90"]
    #endif

    func perform(_ operation: Operation, topic: Topic, client: ForumClient, force: Bool = false) async throws -> Bool {
        #if DEBUG
        if Reader.isPreview {
            if operation == .add { sampleIDs.insert(topic.id) }
            if operation == .remove { sampleIDs.remove(topic.id) }
            if operation != .status { revision += 1 }
            return sampleIDs.contains(topic.id)
        }
        #endif
        let webView = try await client.context()
        guard client.site == site, webView.url == site.board, site.destination(topic.url) == .topic(topic.id) else {
            throw ForumError.layout
        }
        if force {
            _ = try await webView.callAsyncJavaScript("delete globalThis.forumSavedIDs; return true",
                                                      arguments: [:], in: nil, contentWorld: .defaultClient)
        }
        let saved = try await Self.submit(operation, topic: topic, in: webView, site: site)
        if operation != .status { revision += 1 }
        return saved
    }

    static func submit(_ operation: Operation, topic: Topic, in webView: WKWebView, site: ForumSite = .primary) async throws -> Bool {
        guard let script, site.destination(topic.url) == .topic(topic.id) else { throw ForumError.layout }
        let arguments = ["operation": operation.rawValue, "tid": topic.id,
                         "bookmarks": site.favorites.absoluteString, "thread": topic.url.absoluteString]
        let result: String? = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(script + "\nreturn await favoriteAction(operation, tid, bookmarks, thread)",
                                        arguments: arguments, in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? String })
            }
        }
        switch result {
        case "saved": return true
        case "absent": return false
        case "login": throw ForumError.loginCancelled
        case "unavailable": throw ForumError.unavailable
        default: throw ForumError.favoriteUnconfirmed
        }
    }
}
