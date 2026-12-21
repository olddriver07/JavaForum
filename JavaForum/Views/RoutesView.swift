import SwiftUI

struct RoutesView: View {
    @Environment(ForumRoutes.self) private var routes
    @State private var switching: String?
    @State private var enabling: String?

    var body: some View {
        @Bindable var routes = routes
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("当前线路").font(.caption).foregroundStyle(.secondary)
                        Text(routes.site.host).font(.headline)
                    }
                    Spacer()
                    Button { Task { await routes.measureAll() } } label: {
                        if routes.measuring { ProgressView() }
                        else { Label("测速", systemImage: "speedometer") }
                    }
                    .buttonStyle(.bordered).disabled(routes.busy)
                }
                .padding(.vertical, 4)
                Picker("启动时", selection: $routes.mode) {
                    ForEach(ForumRoutes.Mode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden, edges: .top)
            } footer: {
                switch routes.mode {
                case .recommend: Text("每次启动时测速并推荐，由你决定是否切换。")
                case .automatic: Text("下次启动时，当前线路不可用或其他线路明显更快时自动切换。切换域名可能要重新登录。")
                case .fixed: Text("每次启动使用 \(routes.pinnedHost ?? routes.site.host)。故障时可临时切换。")
                }
            }

            Section {
                ForEach(routes.hosts, id: \.self) { host in
                    if host == routes.site.host {
                        routeRow(host)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("current-\(host)")
                    } else {
                        Button { switching = host } label: {
                            routeRow(host)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("route-\(host)")
                        .disabled(routes.busy)
                        .swipeActions {
                            if !ForumRoutes.initial.contains(host), host != routes.pinnedHost {
                                Button("停用", role: .destructive) { routes.disable(host) }
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("论坛线路")
                    Spacer()
                    if let date = routes.measured { Text(date, style: .time) }
                }
            } footer: {
                Text("点域名切换。测速不带登录信息，可能只到达验证页。推荐参考最近 5 次的耗时和成功率。")
            }

            Section {
                Button { Task { await routes.updateDirectory(force: true) } } label: {
                    HStack {
                        Label("检查备用域名", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if routes.updating { ProgressView() }
                    }
                }
                .disabled(routes.updating || routes.verifying != nil)
                if routes.directoryError {
                    Text("未读取到主站的地址列表。保留了原有线路，请确认主站验证已完成后重试。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let last = routes.updated {
                    LabeledContent("上次更新") {
                        Text(last.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "zh_CN"))))
                    }.font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(routes.pending, id: \.self) { host in
                    Button { enabling = host } label: {
                        HStack {
                            Text(host).foregroundStyle(Color.primary)
                            Spacer()
                            if routes.verifying == host { ProgressView() }
                            else { Text("待确认").font(.subheadline) }
                        }
                    }
                    .accessibilityIdentifier("approve-\(host)")
                    .disabled(routes.updating || routes.busy)
                }
            } header: {
                Text("主站公布的地址")
            } footer: {
                Text("每天首次打开时检查主站。新地址需确认并通过匿名访问测试后才会加入线路。各域名独立登录。")
            }
        }
        .navigationTitle("线路管理")
        .navigationBarTitleDisplayMode(.inline)
        .alert("切换到 \(switching ?? "")？", isPresented: isPresent($switching), presenting: switching) { host in
            Button("切换线路") { routes.select(host) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text(routes.mode == .fixed ? "将固定使用该域名并回到板块首页，可能需要单独登录。" : "将回到板块首页。新域名可能需要单独登录，原有登录状态会保留。")
        }
        .alert("启用 \(enabling ?? "")？", isPresented: isPresent($enabling), presenting: enabling) { host in
            Button("验证并启用") { Task { await routes.approve(host) } }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("请核对域名。通过匿名论坛入口检查后，此地址会加入测速和自动选择范围。")
        }
        .alert("未通过论坛入口检查", isPresented: $routes.verificationFailed) {
            Button("知道了") {}
        } message: { Text("该地址仍在待确认列表中，可以稍后重试。") }
    }

    private func isPresent(_ value: Binding<String?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func routeRow(_ host: String) -> some View {
        let readings = routes.history(for: host)
        let latest = readings.last
        let current = host == routes.site.host
        return HStack(spacing: 10) {
            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(current ? Color.accentColor : Color.secondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 4) {
                Text(host).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 7) {
                    if routes.recommended == host {
                        Text("推荐").foregroundStyle(Color.accentColor).bold()
                    }
                    if let latest {
                        switch latest.page {
                        case .board: Text("板块")
                        case .verification: Text("验证页")
                        case .unreachable: Text("无法连接")
                        case .unexpected: Text("响应异常")
                        }
                        Text("\(readings.filter(\.usable).count)/\(readings.count) 成功")
                    } else { Text("等待测速") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            if let ms = latest?.milliseconds {
                Text("\(ms) ms").font(.subheadline.monospacedDigit())
            } else { Text("—").foregroundStyle(.secondary) }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
