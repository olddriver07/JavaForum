import SwiftUI
import WebKit

extension View {
    func readerScreen(_ reader: Reader, canRefresh: Bool = true) -> some View {
        self
            .overlay {
                if reader.page == nil {
                    if let error = reader.error {
                        ContentUnavailableView {
                            Label("无法加载", systemImage: "exclamationmark.bubble")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("重试") { Task { await reader.retry() } }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        ProgressView("正在载入…")
                    }
                }
            }
            .refreshable { if canRefresh { await reader.refresh() } }
            .task { await reader.start() }
            .onDisappear { reader.stopPreloading() }
            .safeAreaInset(edge: .top, spacing: 0) {
                if reader.showingStale {
                    Label("网络暂不可用，正在显示缓存", systemImage: "wifi.slash")
                        .font(.caption).frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(.thinMaterial)
                }
            }
            .modifier(ReaderRouteEvents(reader: reader))
            .sheet(isPresented: Binding(get: { reader.browser.needsLogin }, set: {
                if !$0 { reader.browser.cancelLogin() }
            })) {
                LoginView(browser: reader.browser)
            }
    }
}

private struct ReaderRouteEvents: ViewModifier {
    let reader: Reader
    @Environment(ForumRoutes.self) private var routes

    func body(content: Content) -> some View {
        content
            .task(id: reader.connectionFailed) {
                if reader.connectionFailed { await routes.connectionFailed(on: reader.browser.site) }
            }
            .onChange(of: reader.browser.needsLogin) { wasPresented, presented in
                if presented { reader.session.clearPages() }
                if wasPresented && !presented && reader.browser.site == .primary && routes.directoryError {
                    Task { await routes.updateDirectory() }
                }
            }
    }
}

struct PageFooter: View {
    let reader: Reader
    @State private var visible = false

    var body: some View {
        VStack(spacing: 12) {
            if let error = reader.error {
                Text(error)
                Button("重试") { Task { await reader.retry() } }
            } else if let next = reader.page?.next {
                ProgressView().task(id: visible ? next : nil) {
                    if visible { await reader.more() }
                }
            } else {
                Text("已读到最后一页").font(.footnote)
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .onScrollVisibilityChange(threshold: 0.05) { visible = $0 }
        .listRowSeparator(.hidden)
    }
}

private struct LoginView: View {
    let browser: ForumBrowser
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("请在论坛原页完成验证。勾选站点的自动登录选项，可在下次打开时保留登录状态。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.vertical, 10)
                Divider()
                WebPage(webView: browser.webView)
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(browser.site.host)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { browser.cancelLogin() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("已登录") { browser.checkLogin() }
                }
            }
        }
    }
}

private struct WebPage: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
