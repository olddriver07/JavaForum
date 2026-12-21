import SwiftUI

struct SettingsView: View {
    @Environment(ForumRoutes.self) private var routes
    @Environment(ReadingSession.self) private var session
    @Environment(ReadingSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bytes: Int?
    @State private var confirmClear = false
    @State private var clearing = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
                Section("外观") {
                    HStack(spacing: 12) {
                        ForEach(ReadingSettings.Appearance.allCases, id: \.self) { choice in
                            AppearanceButton(choice: choice, selected: choice == settings.appearance) {
                                settings.appearance = choice
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    Toggle(isOn: $settings.showThumbnails) {
                        Label("列表配图", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("show-thumbnails")
                    Picker(selection: $settings.imageMode) {
                        ForEach(ReadingSettings.ImageMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    } label: {
                        Label("图片加载", systemImage: "photo")
                    }
                    .accessibilityIdentifier("image-mode")
                    Toggle(isOn: $settings.gifAutoplay) {
                        Label("GIF 自动播放", systemImage: "play.rectangle")
                    }
                    .accessibilityIdentifier("gif-autoplay")
                } header: {
                    Text("阅读")
                } footer: {
                    if reduceMotion {
                        Text("系统已开启「减弱动态效果」，动图需点按播放。")
                    } else if settings.imageMode != .automatic {
                        Text("限制自动加载时，已缓存的图片仍可显示。进入帖子后，点按占位图可单独加载。")
                    }
                }

                Section {
                    NavigationLink {
                        RoutesView()
                    } label: {
                        LabeledContent {
                            Text(session.site.host).lineLimit(1).minimumScaleFactor(0.78)
                        } label: {
                            Label("线路管理", systemImage: "speedometer")
                        }
                    }
                    .accessibilityIdentifier("routes-settings")
                    Toggle(isOn: Binding(
                        get: { settings.cacheEnabled && settings.preload },
                        set: { settings.preload = $0 }
                    )) {
                        Label("Wi-Fi 预加载", systemImage: "wifi")
                    }
                    .disabled(!settings.cacheEnabled)
                    .accessibilityIdentifier("wifi-preload")
                } header: {
                    Text("网络")
                } footer: {
                    if !settings.cacheEnabled {
                        Text("开启缓存后可使用预加载。")
                    } else if settings.preload {
                        Text("接近页尾时，仅预读下一页文字，最多 512 KB。蜂窝网络、个人热点和低数据模式下暂停。")
                    }
                }

                Section {
                    Toggle(isOn: $settings.cacheEnabled) {
                        Label("网页与图片缓存", systemImage: "square.stack.3d.up")
                    }
                    .accessibilityIdentifier("cache-enabled")
                    Button { confirmClear = true } label: {
                        HStack {
                            Label("清理缓存", systemImage: "trash")
                            Spacer()
                            if clearing {
                                ProgressView()
                            } else if let bytes {
                                Text("\(session.pageCount) 页 · \(diskSize(bytes))")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("clear-cache")
                    .disabled(clearing)
                } header: {
                    Text("存储")
                } footer: {
                    Text("最近 20 页仅保存在内存中。图片最多保存 7 天，上限 96 MB。关闭缓存会清理已存内容，保留登录状态。")
                }
                LocalBackupSection(app: "JavaForum",
                    explanation: "备份外观、阅读和线路偏好。登录状态、网站收藏、缓存及安全验证不随备份迁移。",
                    capture: { ReaderBackup(settings: settings, routes: routes) },
                    review: { try $0.review(routes: routes) },
                    apply: { try $0.restore(settings: settings, routes: routes) })
            }
            .tint(.accentColor)
            .navigationTitle("设置")
            .task(id: settings.cacheEnabled) {
                bytes = settings.cacheEnabled ? await settings.images.diskUsage() : 0
            }
            .alert("清理缓存？", isPresented: $confirmClear) {
                Button("清理", role: .destructive) {
                    clearing = true
                    Task {
                        await session.clearCache()
                        bytes = await settings.images.diskUsage()
                        clearing = false
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清除暂存的网页和图片，当前阅读位置、论坛收藏和登录状态都会保留。")
            }
        }
    }

    private func diskSize(_ count: Int) -> String {
        if count == 0 { return "0 MB" }
        return ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .memory)
    }
}

private struct AppearanceButton: View {
    let choice: ReadingSettings.Appearance
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 9) {
                ZStack {
                    sample(dark: choice == .dark)
                    if choice == .system {
                        sample(dark: true)
                            .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                    }
                }
                .frame(maxWidth: 104).frame(height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.28),
                                      lineWidth: selected ? 2 : 1)
                }
                HStack(spacing: 4) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    Text(choice.label)
                        .fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(Color.primary)
                }
                .font(.footnote)
                .minimumScaleFactor(0.76)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("theme-\(choice.rawValue)")
    }

    private func sample(dark: Bool) -> some View {
        let ink: Color = dark ? .white : .black
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(dark ? Color(red: 0.3, green: 0.85, blue: 0.77) : Color(red: 0, green: 0.43, blue: 0.435)).frame(width: 12, height: 12)
                Capsule().fill(ink.opacity(0.8)).frame(height: 5)
            }
            Capsule().fill(ink.opacity(0.36)).frame(height: 4)
            Capsule().fill(ink.opacity(0.18)).frame(height: 4).padding(.trailing, 19)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(dark ? Color(white: 0.115) : Color.white)
    }
}
