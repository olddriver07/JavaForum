import Foundation

nonisolated struct Topic: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let url: URL
    let title: String
    let author: String
    let date: String
    let replies: String
    let pinned: Bool
    var images: [URL] = []
    var section: String?
    var authorID: String?
    var avatar: URL?
}

nonisolated struct Post: Decodable, Sendable, Identifiable {
    let id: String
    let authorID: String
    let author: String
    let date: String
    let floor: String
    let original: Bool
    let blocks: [Block]
    var comments: [Comment] = []
    var avatar: URL?
    var source: URL? = nil
    var moreComments: Bool? = nil
    var canComment: Bool? = nil

    struct Comment: Decodable {
        let author: String
        let date: String
        let blocks: [Block]
        var authorID: String?
        var avatar: URL?
    }

    struct Block: Decodable {
        var runs: [Run]?
        var image: URL?
        var quote: Bool?
        var alignment: String?
    }

    struct Run: Decodable {
        let text: String
        var bold: Bool?
        var italic: Bool?
        var underline: Bool?
        var strike: Bool?
        var mono: Bool?
        var scale: Double?
        var color: Int?
        var background: Int?
        var resource: ResourceLink?
        var link: URL?
    }

    func isBy(_ owner: Post?) -> Bool {
        if original { return true }
        guard let owner else { return false }
        if !owner.authorID.isEmpty { return authorID == owner.authorID }
        return !author.isEmpty && author == owner.author
    }
}

nonisolated struct BoardMenu: Decodable, Sendable {
    struct Choice: Decodable, Sendable {
        let name: String
        let url: URL
        let selected: Bool
    }
    var category: [Choice]
    var special: [Choice]
    var time: [Choice]
    var order: [Choice]
    var quick: [Choice]
    var empty = false
}

nonisolated struct ForumPage: Decodable, Sendable {
    enum Kind: String, Decodable { case board, favorites, authorTopics, searchForm, results, thread, login, unknown }
    let kind: Kind
    var topics: [Topic]
    var posts: [Post]
    let title: String
    var next: URL?
    var boardMenu: BoardMenu?

    mutating func append(_ page: ForumPage) {
        var topicIDs = Set(topics.map(\.id))
        var postIDs = Set(posts.map(\.id))
        topics += page.topics.filter { topicIDs.insert($0.id).inserted }
        posts += page.posts.filter { postIDs.insert($0.id).inserted }
        next = page.next
    }
}
