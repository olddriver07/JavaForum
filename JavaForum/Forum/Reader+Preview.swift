#if DEBUG
import UIKit
import ImageIO
import UniformTypeIdentifiers

extension Reader {
    static var isPreview: Bool {
        ProcessInfo.processInfo.arguments.contains("-offline-reader") ||
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // Deterministic, offline screen data. The tests never need a forum account.
    static func preview(_ url: URL, site: ForumSite) -> ForumPage {
        if case .authorTopics(let authorID) = site.destination(url) {
            let topic = Topic(id: "92", url: URL(string: "https://\(site.host)/forum/forum.php?mod=viewthread&tid=92")!,
                              title: "作者的旅行手记 · \(authorID)", author: "", date: "2026-08-17",
                              replies: "5", pinned: false, section: "旅行")
            return ForumPage(kind: .authorTopics, topics: [topic], posts: [], title: "", next: nil)
        }
        if case .topic = site.destination(url) {
            let isPhotoTopic = ForumSite.parameter("tid", in: url) == "2"
            let posts = (1...9).map { index in
                let isOwner = index == 1 || index == 4
                let runs: [Post.Run] = index == 1 ? [
                    .init(text: "周末的海岸线", bold: true, scale: 1.15, color: 0x157F9C),
                    .init(text: "\n原图下载："),
                    .init(text: "旅行相册", resource: .init(kind: .baidu, address: "https://pan.baidu.com/s/demo", code: "Ab12")),
                    .init(text: "\n提取码：Ab12\n精简版："),
                    .init(text: "Summer.zip", resource: .init(kind: .magnet, address: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000&dn=Summer.zip", code: nil))
                ] : [.init(text: "第 \(index) 楼的内容")] + (index == 2 ? [
                    .init(text: "\n"), .init(text: "查看拍摄地点", link: URL(string: "https://example.invalid/guide?day=2"))
                ] : [])
                let comments: [Post.Comment] = index == 1 ? [
                    .init(author: "小舟", date: "2026-08-16 14:33", blocks: [.init(runs: [.init(text: "谢谢分享，第二张是在哪里拍的？")])], authorID: "9")
                ] : []
                var blocks = [Post.Block(runs: runs)]
                if index == 2 {
                    let file = isPhotoTopic ? "preview.jpg" : "image.php?id=12"
                    blocks.append(.init(image: URL(string: "https://example.invalid/\(file)")))
                }
                return Post(id: "\(index)", authorID: isOwner ? "7" : "8", author: isOwner ? "海岸" : "远山",
                            date: "2026-08-16 14:30", floor: "\(index)", original: index == 1,
                            blocks: blocks, comments: comments,
                            avatar: isOwner ? URL(string: "https://example.invalid/avatar.jpg") : nil)
            }
            return ForumPage(kind: .thread, topics: [], posts: posts, title: "夏日旅行笔记", next: nil)
        }
        if url == site.favorites || url == site.search {
            let saved = url == site.favorites
            let id = saved ? "90" : "91"
            let topic = Topic(id: id, url: URL(string: "https://\(site.host)/forum/forum.php?mod=viewthread&tid=\(id)")!,
                              title: saved ? "周末旅行清单" : "夏日旅行笔记", author: saved ? "" : "海岸",
                              date: "2026-08-16", replies: "", pinned: false)
            return ForumPage(kind: saved ? .favorites : .results, topics: [topic], posts: [], title: "", next: nil)
        }
        let second = ForumSite.parameter("page", in: url) == "2"
        let board: ForumBoard = ForumSite.parameter("fid", in: url) == "36" ? .second : .main
        let filters = site.boardFilters(url) ?? [:]
        let offset = board == .main ? 0 : 100
        let thumbnails = (1...(board == .main ? 1 : 6)).map {
            URL(string: "https://example.invalid/preview.jpg?index=\($0)")!
        }
        let topics = (second ? 21...40 : 1...20).map { row in
            let id = offset + row
            return Topic(id: "\(id)", url: URL(string: "https://\(site.host)/forum/forum.php?mod=viewthread&tid=\(id)")!,
                  title: "\(board == .main ? "旅行笔记" : "旅行问答") · 第 \(row) 篇", author: "海岸", date: "2026-08-16 14:30", replies: "8", pinned: row <= 2,
                  images: row == 2 ? thumbnails : [], authorID: "7",
                  avatar: URL(string: "https://example.invalid/avatar.jpg"))
        }
        let base = site.boardURL(board)
        func option(_ name: String, _ query: String = "", _ active: Bool = false) -> BoardMenu.Choice {
            let link = URL(string: base.absoluteString + query)!
            return .init(name: name, url: link, selected: active)
        }
        let category = filters["typeid"]
        let keep = category.map { "&typeid=" + $0 } ?? ""
        let order = filters["orderby"]
        let quick = filters["filter"]
        let labels = board == .main ? ["交流", "日本", "韩国", "欧美", "国产", "动漫游戏", "性息", "字幕"] : ["带带我", "已上车", "上车中"]
        var categories = [option("全部", "", category == nil && filters["sortid"] == nil)]
        for (index, label) in labels.enumerated() {
            let value = String(index + (board == .main ? 7 : 4))
            categories.append(option(label, "&filter=typeid&typeid=" + value, category == value))
        }
        if board == .second {
            categories.append(option("求福利帶帶我", "&filter=sortid&sortid=1", filters["sortid"] == "1"))
        }
        let periods = [("一天", "86400"), ("兩天", "172800"), ("一周", "604800"), ("一個月", "2592000"), ("三個月", "7948800")]
        let times = periods.map { name, value in
            option(name, "&orderby=lastpost&filter=dateline&dateline=" + value + keep, filters["dateline"] == value)
        }
        let menu = BoardMenu(
            category: categories,
            special: [option("全部主題", "", filters["specialtype"] == nil)] +
                (board == .main ? [option("投票", "&filter=specialtype&specialtype=poll", filters["specialtype"] == "poll")] : []),
            time: [option("全部時間", "", filters["dateline"] == nil)] + times,
            order: [option("默認排序", "", order == nil),
                    option("發帖時間", "&filter=author&orderby=dateline" + keep, order == "dateline"),
                    option("回復/查看", "&filter=reply&orderby=replies" + keep, order == "replies"),
                    option("查看", "&filter=reply&orderby=views" + keep, order == "views"),
                    option("最後發表", "&filter=lastpost&orderby=lastpost" + keep, order == "lastpost"),
                    option("熱門", "&filter=heat&orderby=heats", order == "heats")],
            quick: [option("最新", "&filter=lastpost&orderby=lastpost" + keep, quick == "lastpost"),
                    option("熱門", "&filter=heat&orderby=heats", quick == "heat"),
                    option("熱帖", "&filter=hot", quick == "hot"),
                    option("精華", "&filter=digest&digest=1" + keep, quick == "digest")])
        return ForumPage(kind: .board, topics: topics, posts: [], title: "",
                         next: second ? nil : url.appending(queryItems: [.init(name: "page", value: "2")]),
                         boardMenu: menu)
    }

    static func previewImage(_ url: URL) throws -> Images.Payload {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let avatar = url.lastPathComponent == "avatar.jpg"
        let size = avatar ? CGSize(width: 96, height: 96) : CGSize(width: 480, height: 260)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        func draw(_ offset: Double) -> UIImage {
            renderer.image { context in
                UIColor(red: 0.12, green: 0.55, blue: 0.61, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                if avatar {
                    UIImage(systemName: "person.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                        .draw(in: CGRect(x: 18, y: 18, width: 60, height: 60))
                } else {
                    UIColor(red: 1, green: 0.84, blue: 0.51, alpha: 1).setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: 288 + offset * 42, y: 50 - offset * 24,
                                                             width: 66, height: 66))
                    UIColor(red: 0.55, green: 0.83, blue: 0.79, alpha: 1).setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: -64, y: 100, width: 335, height: 260))
                    UIColor(red: 0.05, green: 0.34, blue: 0.41, alpha: 1).setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: 90, y: 130, width: 510, height: 280))
                    UIImage(systemName: "cloud.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                        .draw(in: CGRect(x: 84 - offset * 45, y: 42, width: 64, height: 36))
                }
            }
        }
        if url.lastPathComponent != "image.php" {
            return .init(data: draw(0).pngData()!, cacheable: true)
        }
        let data = NSMutableData()
        let frames = 16
        guard let gif = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)
        else { throw URLError(.cannotDecodeContentData) }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0..<frames {
            let image = draw(sin(2 * .pi * Double(index) / Double(frames)))
            CGImageDestinationAddImage(gif, image.cgImage!, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: index == 0 ? 0.22 : 0.10]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else { throw URLError(.cannotDecodeContentData) }
        return .init(data: data as Data, cacheable: true)
    }
}
#endif
