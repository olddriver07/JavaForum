import Foundation

nonisolated enum ForumBoard: String, CaseIterable, Sendable {
    case main = "2"
    case second = "36"

    var name: String {
        switch self {
        case .main: "老司机福利讨论区"
        case .second: "求福利带带我"
        }
    }
}

// Each navigation stack uses an immutable origin, including login and pagination.
nonisolated struct ForumSite: Hashable, Sendable {
    static let primary = ForumSite(host: "www.javbus.com")!
    let host: String
    let root: URL

    init?(host: String) {
        guard host.count <= 100,
              host.range(of: #"^www\.[a-z0-9][a-z0-9-]{0,61}[a-z0-9]\.[a-z]{2,24}\z"#,
                         options: .regularExpression) != nil,
              let root = URL(string: "https://\(host)/"), root.host == host else { return nil }
        self.host = host
        self.root = root
    }

    private func url(_ path: String) -> URL {
        URL(string: "forum/" + path, relativeTo: root)!.absoluteURL
    }

    var search: URL { url("search.php?mod=forum") }
    var favorites: URL { url("home.php?mod=space&do=favorite&view=me") }
    var board: URL { boardURL(.main) }
    func boardURL(_ board: ForumBoard) -> URL {
        url("forum.php?mod=forumdisplay&fid=\(board.rawValue)")
    }
    var login: URL { url("member.php?mod=logging&action=login") }

    // The forum's "主题" link also works for users whose name only links to their profile.
    func authorTopics(_ id: String) -> URL? {
        guard let number = Int(id), number > 0, id == String(number) else { return nil }
        return url("home.php?mod=space&uid=\(id)&do=thread&type=thread&view=me&from=space")
    }

    func trusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == host && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }

    func isLogin(_ url: URL) -> Bool {
        trusted(url) && (url.path == "/doc/driver-verify" || url.path == login.path)
    }

    static func parameter(_ name: String, in url: URL) -> String? {
        let matches = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == name }
        return matches?.count == 1 ? matches?.first?.value : nil
    }

    enum Destination: Equatable {
        case board(ForumBoard), favorites, search
        case topic(String), authorTopics(String)
    }

    func destination(_ url: URL) -> Destination? {
        guard trusted(url) else { return nil }
        if url.path == favorites.path, Self.parameter("mod", in: url) == "space",
           Self.parameter("do", in: url) == "favorite", Self.parameter("view", in: url) == "me" {
            return .favorites
        }
        if url.path == favorites.path, Self.parameter("mod", in: url) == "space",
           Self.parameter("do", in: url) == "thread", Self.parameter("type", in: url) == "thread",
           Self.parameter("view", in: url) == "me", let id = Self.parameter("uid", in: url), authorTopics(id) != nil {
            return .authorTopics(id)
        }
        if url.path == search.path, Self.parameter("mod", in: url) == "forum" { return .search }
        guard url.path == board.path else { return nil }
        switch Self.parameter("mod", in: url) {
        case "forumdisplay":
            guard let id = Self.parameter("fid", in: url), let board = ForumBoard(rawValue: id) else { return nil }
            return .board(board)
        case "viewthread":
            guard let id = Self.parameter("tid", in: url), let number = Int(id), number > 0 else { return nil }
            return .topic(id)
        default:
            return nil
        }
    }

    // Discuz repeats equal typeid/orderby/etc. in its own links, including the next page.
    // Compare their effective values, but never accept a conflicting parameter or action.
    func boardFilters(_ url: URL) -> [String: String]? {
        guard case .board = destination(url), url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        var filters: [String: String] = [:]
        for item in items {
            guard let value = item.value, !value.isEmpty else { return nil }
            switch item.name {
            case "mod", "fid": continue
            case "page":
                guard Self.parameter("page", in: url) != nil, let page = Int(value), page > 0 else { return nil }
                continue
            case "filter", "orderby", "specialtype":
                guard value.count < 32, value.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
            case "typeid", "sortid", "dateline", "digest", "rewardtype":
                guard let number = Int(value), number >= 0, String(number) == value else { return nil }
            default: return nil
            }
            if let existing = filters[item.name], existing != value { return nil }
            filters[item.name] = value
        }
        return filters
    }

    func nextPage(_ candidate: URL?, after url: URL) -> URL? {
        guard let candidate, let current = destination(url), destination(candidate) == current,
              let page = Int(Self.parameter("page", in: url) ?? "1"), page > 0, page < Int.max,
              Int(Self.parameter("page", in: candidate) ?? "") == page + 1 else { return nil }
        if case .board = current {
            guard let filters = boardFilters(url), let next = boardFilters(candidate) else { return nil }
            // Both boards drop the heat query from their next links. The server accepts it
            // with page=N, while the bare link would silently switch to default results.
            if filters == ["filter": "heat", "orderby": "heats"], next.isEmpty {
                return candidate.appending(queryItems: [.init(name: "filter", value: "heat"),
                                                        .init(name: "orderby", value: "heats")])
            }
            guard next == filters else { return nil }
        }
        if current == .search {
            guard let id = Self.parameter("searchid", in: url), Self.parameter("searchid", in: candidate) == id else { return nil }
        }
        return candidate
    }
}
