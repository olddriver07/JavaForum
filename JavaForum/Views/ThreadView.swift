import SwiftUI
import WebKit

struct ThreadView: View {
    let topic: Topic
    @State private var reader: Reader
    @State private var ownerOnly = false
    @State private var selectedImage: Photo?
    @State private var notice: CopyNotice?
    @State private var originalComments: Post?
    @Environment(Favorites.self) private var favorites
    @State private var saved: Bool?
    @State private var checking = false
    @State private var retriedLogin = false
    @State private var confirmRemoval = false

    init(topic: Topic, session: ReadingSession) {
        self.topic = topic
        _reader = State(initialValue: Reader(topic.url, session: session))
    }

    var body: some View {
        List {
            if let page = reader.page {
                Text(page.title.isEmpty ? topic.title : page.title)
                    .font(.title2.bold())
                    .lineSpacing(4)
                    .padding(.vertical, 6)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                let owner = page.posts.first(where: \.original)
                ForEach(ownerOnly ? page.posts.filter { $0.isBy(owner) } : page.posts) { post in
                    PostRow(post: post, owner: post.isBy(owner),
                            showPhoto: { selectedImage = $0 }, copy: copy,
                            showComments: { originalComments = post })
                        .onScrollVisibilityChange(threshold: 0.05) { visible in
                            if visible && !ownerOnly { reader.nearEnd(post.id) }
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                        .listRowBackground(Color.clear)
                }
                PageFooter(reader: reader).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("帖子")
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(ownerOnly ? "全部回复" : "只看楼主") { ownerOnly.toggle() }
                    .font(.subheadline)
                    .accessibilityIdentifier("owner-filter")
                    .disabled(reader.page?.posts.contains(where: \.original) != true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if saved == true { confirmRemoval = true }
                    else { Task { await bookmark(saved == nil ? .status : .add) } }
                } label: {
                    if checking { ProgressView() }
                    else { Image(systemName: saved == true ? "bookmark.fill" : (saved == nil ? "arrow.clockwise" : "bookmark")) }
                }
                .accessibilityLabel(saved == true ? "取消收藏" : (saved == nil ? "重新检查收藏" : "收藏帖子"))
                .disabled(checking || reader.loading || reader.page == nil)
            }
        }
        .confirmationDialog("从网站的收藏中移除此帖？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("取消收藏", role: .destructive) { Task { await bookmark(.remove) } }
            Button("保留", role: .cancel) {}
        }
        .readerScreen(reader, canRefresh: !checking)
        .task(id: reader.refreshCount) {
            if reader.page != nil && !reader.showingStale { await bookmark(.status) }
        }
        .overlay(alignment: .bottom) { CopyFeedback(notice: $notice) }
        .environment(\.viewerPresented, selectedImage != nil)
        .accessibilityHidden(selectedImage != nil)
        .fullScreenCover(item: $selectedImage) { photo in PhotoViewer(photo: photo) }
        .sheet(item: $originalComments) { post in
            CommentPage(topic: topic, post: post)
        }
    }

    private func copy(_ link: ResourceLink) {
        ResourceClipboard.copy(link.copyText)
        notice = CopyNotice(message: link.code == nil ? "已复制链接" : "已复制链接和提取码", resource: link)
    }

    private func bookmark(_ action: Favorites.Operation) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let result = try await favorites.perform(action, topic: topic, client: reader.session.client,
                                                      force: reader.refreshCount > 1 || !reader.session.settings.cacheEnabled)
            saved = result
            retriedLogin = false
            if action != .status {
                notice = CopyNotice(message: result ? "已收藏到论坛" : "已取消收藏")
            }
        } catch ForumError.loginCancelled {
            saved = nil
            // A public thread can remain readable even when favorites still require login.
            guard !retriedLogin else {
                notice = CopyNotice(message: "请在「我的收藏」中重新登录后再试。", failed: true)
                return
            }
            retriedLogin = true
            reader.session.clearPages()
            await reader.refresh()
        } catch {
            saved = nil
            notice = CopyNotice(message: (error as? ForumError ?? .unavailable).localizedDescription, failed: true)
        }
    }
}

private struct PostRow: View {
    let post: Post
    let owner: Bool
    let showPhoto: (Photo) -> Void
    let copy: (ResourceLink) -> Void
    let showComments: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: post.original ? 14 : 8) {
            HStack(spacing: 10) {
                AuthorLabel(name: post.author, id: post.authorID, avatar: post.avatar,
                            owner: owner, date: post.date, size: post.original ? 39 : 22,
                            square: true, inlineDate: !post.original)
                Spacer()
                if !post.floor.isEmpty {
                    Text("#\(post.floor)").font(.subheadline.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if post.blocks.isEmpty && post.comments.isEmpty {
                Text("此楼层没有可显示的内容").foregroundStyle(.secondary)
            }
            PostContent(blocks: post.blocks, showPhoto: showPhoto, copy: copy)
            if !post.comments.isEmpty || post.canComment == true || post.moreComments == true {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("点评", systemImage: "bubble.left.and.text.bubble.right")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        if post.moreComments == true || post.canComment == true {
                            Button(post.moreComments == true ? "查看全部点评" : "写点评", action: showComments)
                                .font(.footnote).buttonStyle(.borderless)
                        }
                    }
                    ForEach(post.comments.indices.prefix(expanded ? post.comments.count : 3), id: \.self) { index in
                        let comment = post.comments[index]
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                AuthorLabel(name: comment.author, id: comment.authorID, avatar: comment.avatar,
                                            date: comment.date, size: 18, square: true, inlineDate: true)
                                Spacer(minLength: 0)
                            }
                            PostContent(blocks: comment.blocks, compact: true, showPhoto: showPhoto, copy: copy)
                        }
                    }
                    if post.comments.count > 3 {
                        Button(expanded ? "收起点评" : "展开其余 \(post.comments.count - 3) 条点评") { expanded.toggle() }
                            .font(.footnote).buttonStyle(.borderless)
                    }
                }
                .padding(12)
                .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, post.original ? 15 : 11)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

// If the site offers additional comment pages or a composer, keep its controls and permissions intact.
private struct CommentPage: View {
    let topic: Topic
    let post: Post
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OriginalCommentView(topic: topic, post: post)
                .navigationTitle("原帖点评")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct OriginalCommentView: UIViewRepresentable {
    let topic: Topic
    let post: Post

    @Environment(\.forumSite) private var site
    func makeCoordinator() -> Coordinator { Coordinator(site: site) }
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        let url = post.source.flatMap { site.destination($0) == .topic(topic.id) ? $0 : nil } ?? topic.url
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.fragment = (post.moreComments == true ? "comment_" : "post_") + post.id
        view.load(URLRequest(url: parts?.url ?? url))
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let site: ForumSite
        init(site: ForumSite) { self.site = site }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
            guard let url = action.request.url, site.trusted(url),
                  url.path.hasPrefix("/forum/") || site.isLogin(url) else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
