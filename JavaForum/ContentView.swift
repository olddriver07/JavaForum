import SwiftUI

struct ContentView: View {
    @State private var routes = ForumRoutes()
    @State private var settings = ReadingSettings()
    @State private var network = NetworkState()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if routes.preparing {
                ProgressView("正在选择论坛线路…")
            } else {
                ForumTabs(site: routes.site, settings: settings, network: network)
                    .id(routes.site)
                    .environment(\.forumSite, routes.site)
            }
        }
        .environment(routes)
        .environment(settings)
        .environment(network)
        .preferredColorScheme(settings.appearance.scheme)
        .task {
            network.start()
            await routes.launch()
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active && routes.measured != nil {
                Task { await routes.updateDirectory() }
            }
        }
        .alert("当前线路无法连接", isPresented: Binding(
            get: { routes.alternative != nil },
            set: { if !$0 { routes.alternative = nil } }
        ), presenting: routes.alternative) { alternative in
            Button(routes.mode == .fixed ? "临时切换" : "切换线路") {
                routes.acceptFallback(alternative)
            }
            Button("留在当前线路", role: .cancel) {}
        } message: { alternative in
            Text("切换到 \(alternative) 将回到板块首页，新域名可能需要重新登录。")
        }
    }
}

private struct ForumTabs: View {
    let site: ForumSite
    @State private var favorites: Favorites
    @State private var session: ReadingSession
    @Environment(\.scenePhase) private var phase

    init(site: ForumSite, settings: ReadingSettings, network: NetworkState) {
        _session = State(initialValue: ReadingSession(site: site, settings: settings, network: network))
        self.site = site
        _favorites = State(initialValue: Favorites(site: site))
    }

    var body: some View {
        TabView {
            Tab("板块", systemImage: "text.bubble") {
                ForumStack {
                    TopicList(url: site.board, session: session)
                        .navigationTitle("板块")
                        // Keep the refresh control in the list when the large-title bar is hidden.
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
            Tab("搜索", systemImage: "magnifyingglass") {
                SearchView()
            }
            Tab("收藏", systemImage: "bookmark") {
                ForumStack {
                    TopicList(url: site.favorites, session: session)
                        .navigationTitle("我的收藏")
                }
            }
            Tab("设置", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .environment(favorites)
        .environment(session)
        .onChange(of: session.canPreload) { _, enabled in
            if !enabled { session.cancelPreload() }
        }
        .onChange(of: session.settings.cacheEnabled) { _, enabled in
            if !enabled { Task { await session.clearCache() } }
        }
        .onChange(of: phase, initial: true) { _, value in
            session.foreground = value == .active
        }
        .onDisappear { session.cancelPreload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            session.clearPages()
            Task { await session.settings.images.trimMemory() }
        }
        #if DEBUG
        .modifier(OfflineLinkHandler())
        #endif
    }
}

#if DEBUG
// Show the exact URL requested by the UI without launching another app in offline tests.
private struct OfflineLinkHandler: ViewModifier {
    @State private var destination = ""
    @State private var presented = false

    func body(content: Content) -> some View {
        if Reader.isPreview {
            content
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "https" || url.scheme == "http" else { return .discarded }
                    destination = url.absoluteString
                    presented = true
                    return .handled
                })
                .alert("打开链接", isPresented: $presented) {
                    Button("确定") {}
                } message: { Text(destination) }
        } else { content }
    }
}
#endif

// Each tab owns its full path, including alternating author lists and discussions.
private struct ForumStack<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var path = NavigationPath()
    @Environment(ReadingSession.self) private var session

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: Topic.self) { topic in ThreadView(topic: topic, session: session) }
                .navigationDestination(for: AuthorPage.self) { page in
                    TopicList(url: page.url, session: session)
                        .navigationTitle("\(page.name)的主题")
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
        .environment(\.showAuthor, { path.append($0) })
    }
}

private struct SearchView: View {
    @Environment(ReadingSession.self) private var session
    @State private var input = ""
    @State private var query = ""

    var body: some View {
        ForumStack {
            Group {
                if query.isEmpty {
                    ContentUnavailableView("搜索帖子", systemImage: "magnifyingglass",
                                           description: Text("输入关键词，搜索论坛中的主题。"))
                } else {
                    TopicList(url: session.site.search, session: session, query: query).id(query)
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $input, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索论坛")
            .autocorrectionDisabled()
            .onSubmit(of: .search) { query = input.trimmingCharacters(in: .whitespacesAndNewlines) }
            .onChange(of: input) { _, value in if value.isEmpty { query = "" } }
        }
    }
}

private struct TopicList: View {
    @Environment(Favorites.self) private var favorites
    @State private var lastRevision: Int?
    @State private var reader: Reader
    @State private var selectedURLs: [ForumBoard: URL] = [:]
    @State private var previousMenu: BoardMenu?

    init(url: URL, session: ReadingSession, query: String? = nil) {
        _reader = State(initialValue: Reader(url, session: session, query: query))
    }

    private func selectBoardPage(_ url: URL) {
        let session = reader.session
        guard case .board(let board) = session.site.destination(url) else { return }
        if url == reader.firstURL {
            Task { await reader.refresh() }
            return
        }
        reader.stopPreloading()
        previousMenu = session.site.destination(reader.firstURL) == .board(board) ? reader.page?.boardMenu : nil
        selectedURLs[board] = url
        reader = Reader(url, session: session)
    }

    var body: some View {
        if case .board(let board) = reader.session.site.destination(reader.firstURL) {
            let site = reader.session.site
            VStack(spacing: 0) {
                BoardControls(board: board, menu: reader.page?.boardMenu ?? previousMenu,
                              filtered: reader.firstURL != site.boardURL(board),
                              switchBoard: { selectBoardPage(selectedURLs[$0] ?? site.boardURL($0)) },
                              open: selectBoardPage, reset: { selectBoardPage(site.boardURL(board)) })
                list.id(reader.firstURL)
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let page = reader.page {
                ForEach(page.topics) { topic in
                    VStack(alignment: .leading, spacing: 10) {
                        TopicRow(topic: topic, kind: page.kind)
                        if reader.session.settings.showThumbnails && !topic.images.isEmpty {
                            thumbnails(for: topic)
                        }
                    }
                    .padding(.vertical, 9)
                    .onScrollVisibilityChange(threshold: 0.05) { visible in
                        if visible { reader.nearEnd(topic.id) }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                }
                if !page.topics.isEmpty || page.next != nil { PageFooter(reader: reader) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if let page = reader.page, page.topics.isEmpty, page.next == nil {
                if page.kind == .board {
                    ContentUnavailableView("没有符合条件的帖子", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text("请更换筛选条件或重置筛选。"))
                        .allowsHitTesting(false)
                } else if page.kind == .favorites {
                    ContentUnavailableView("暂无收藏的帖子", systemImage: "bookmark")
                } else if page.kind == .authorTopics {
                    ContentUnavailableView("暂无可见主题", systemImage: "text.bubble")
                } else {
                    ContentUnavailableView.search
                }
            }
        }
        .readerScreen(reader)
        .task(id: favorites.revision) {
            guard reader.firstURL == reader.browser.site.favorites else { return }
            let revision = favorites.revision
            if let previous = lastRevision, previous != revision { await reader.refresh() }
            lastRevision = revision
        }
    }

    private func thumbnails(for topic: Topic) -> some View {
        GeometryReader { viewport in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 7) {
                    ForEach(topic.images, id: \.self) { url in
                        PostImage(url: url)
                            .frame(width: 108, height: 82)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .allowsHitTesting(false)
                    }
                }
                .frame(minWidth: viewport.size.width, alignment: .leading)
                // Keep the link behind the photos and inside the scrolling content.
                .background {
                    NavigationLink(value: topic) {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                }
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: 82)
    }
}

private struct TopicRow: View {
    let topic: Topic
    let kind: ForumPage.Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            NavigationLink(value: topic) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if topic.pinned {
                        Image(systemName: "pin.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("置顶")
                    }
                    Text(topic.title)
                        .font(.headline)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("topic-\(topic.id)")
            HStack(spacing: 6) {
                if !topic.author.isEmpty {
                    AuthorLabel(name: topic.author, id: kind == .board ? nil : topic.authorID, avatar: topic.avatar)
                }
                if let section = topic.section, !section.isEmpty { Text(section) }
                if !topic.date.isEmpty {
                    Text(kind == .authorTopics ? "最后回复 \(topic.date)" : topic.date).monospacedDigit()
                }
                Spacer(minLength: 0)
                if !topic.replies.isEmpty {
                    Image(systemName: "bubble.left")
                    Text(topic.replies)
                }
            }
            .lineLimit(1)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.trailing, 5)
    }
}
