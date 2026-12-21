import SwiftUI
import UniformTypeIdentifiers

struct PostContent: View {
    let blocks: [Post.Block]
    var compact = false
    let showPhoto: (Photo) -> Void
    let copy: (ResourceLink) -> Void

    var body: some View {
        ForEach(blocks.indices, id: \.self) { index in
            let block = blocks[index]
            if let url = block.image {
                PostImage(url: url, showPhoto: showPhoto).id(url)
            } else if let runs = block.runs {
                let quoted = block.quote == true
                let alignment: TextAlignment = switch block.alignment {
                case "center": .center
                case "right", "end": .trailing
                default: .leading
                }
                FormattedText(runs: runs, compact: compact || quoted, copy: copy)
                    .multilineTextAlignment(alignment)
                    .foregroundStyle(quoted ? Color.secondary : Color.primary)
                    .padding(quoted ? 11 : 0)
                    .frame(maxWidth: .infinity, alignment: alignment == .center ? .center :
                            (alignment == .trailing ? .trailing : .leading))
                    .background {
                        if quoted {
                            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.07))
                            Rectangle().fill(.secondary.opacity(0.45)).frame(width: 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
            }
        }
    }
}

private struct FormattedText: View {
    let runs: [Post.Run]
    let compact: Bool
    let copy: (ResourceLink) -> Void
    @Environment(\.colorScheme) private var appearance
    @Environment(\.openURL) private var openURL
    @ScaledMetric private var bodySize = 17.0

    var body: some View {
        Text(attributed)
            .lineSpacing(compact ? 4 : 6)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                if ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                   url.user == nil, url.password == nil {
                    openURL(url)
                    return .handled
                }
                guard url.host == "inline", let index = Int(url.lastPathComponent),
                      runs.indices.contains(index), let resource = runs[index].resource else { return .discarded }
                if url.scheme == "javaforum-copy" {
                    copy(resource)
                } else if url.scheme == "javaforum-open" {
                    guard let target = URL(string: resource.address),
                          ["https", "http", "magnet", "thunder", "ed2k"].contains(target.scheme?.lowercased() ?? "") else {
                        copy(resource)
                        return .handled
                    }
                    openURL(target) { accepted in
                        if !accepted { copy(resource) }
                    }
                } else { return .discarded }
                return .handled
            })
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        for (index, run) in runs.enumerated() {
            let scale = min(1.7, max(0.8, run.scale ?? 1))
            let size = (compact ? 0.87 : 1) * bodySize * scale
            var part = AttributedString(run.text)
            var font = Font.system(size: size, weight: run.bold == true ? .bold : .regular,
                                   design: run.mono == true ? .monospaced : .default)
            if run.italic == true { font = font.italic() }
            if let resource = run.resource {
                part = AttributedString(resource.caption(run.text))
                part.link = URL(string: "javaforum-open://inline/\(index)")
                part.foregroundColor = .accentColor
                part.underlineStyle = .single
                font = font.weight(.medium)
            } else if let url = run.link {
                if run.text.isEmpty { part = AttributedString("打开链接 · \(url.host ?? "")") }
                part.link = url
                part.foregroundColor = .accentColor
                part.underlineStyle = .single
            } else {
                if let rgb = run.color { part.foregroundColor = color(rgb, ensureContrast: true) }
                if let rgb = run.background { part.backgroundColor = color(rgb).opacity(0.3) }
                if run.underline == true { part.underlineStyle = .single }
            }
            if run.strike == true { part.strikethroughStyle = .single }
            part.font = font
            result.append(part)
            if run.resource != nil {
                result.append(AttributedString("  "))
                var action = AttributedString(" 复制 ")
                action.font = .system(size: size * 0.92, weight: .semibold)
                action.foregroundColor = .accentColor
                action.backgroundColor = .accentColor.opacity(0.14)
                action.link = URL(string: "javaforum-copy://inline/\(index)")
                result.append(action)
            }
        }
        return result
    }

    // Keep emphasis readable when an author chose a very dark or pale color for a white page.
    private func color(_ rgb: Int, ensureContrast: Bool = false) -> Color {
        let r = Double((rgb >> 16) & 255) / 255
        let g = Double((rgb >> 8) & 255) / 255
        let b = Double(rgb & 255) / 255
        guard ensureContrast else { return Color(red: r, green: g, blue: b) }
        let brightness = 0.299 * r + 0.587 * g + 0.114 * b
        if appearance == .dark && brightness < 0.57 {
            let mix = (0.57 - brightness) / (1 - brightness)
            return Color(red: r + (1-r)*mix, green: g + (1-g)*mix, blue: b + (1-b)*mix)
        }
        if appearance == .light && brightness > 0.49 {
            let factor = 0.49 / brightness
            return Color(red: r * factor, green: g * factor, blue: b * factor)
        }
        return Color(red: r, green: g, blue: b)
    }
}

enum ResourceClipboard {
    static func write(_ content: String, to destination: UIPasteboard) {
        destination.setItems([[UTType.utf8PlainText.identifier: content]], options: [.localOnly: true])
    }

    static func copy(_ content: String) {
        #if DEBUG
        if Reader.isPreview {
            let temporary = UIPasteboard.withUniqueName()
            write(content, to: temporary)
            UIPasteboard.remove(withName: temporary.name)
            return
        }
        #endif
        write(content, to: .general)
    }
}

struct CopyNotice: Identifiable {
    let id = UUID()
    let message: String
    var resource: ResourceLink?
    var failed = false
}

struct CopyFeedback: View {
    @Binding var notice: CopyNotice?

    var body: some View {
        if let notice {
            VStack(spacing: 6) {
                Label(notice.message, systemImage: notice.failed ? "exclamationmark.circle" : "checkmark.circle.fill").fontWeight(.medium)
                if let link = notice.resource, let code = link.code {
                    HStack(spacing: 22) {
                        Button("仅复制链接") {
                            ResourceClipboard.copy(link.address)
                            self.notice = CopyNotice(message: "已复制链接")
                        }
                        Button("复制提取码 \(code)") {
                            ResourceClipboard.copy(code)
                            self.notice = CopyNotice(message: "已复制提取码")
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
            .padding(.bottom, 12)
            .sensoryFeedback(.success, trigger: notice.id)
            .task(id: notice.id) {
                do { try await Task.sleep(for: .seconds(notice.resource?.code == nil ? 2 : 5)) }
                catch { return }
                self.notice = nil
            }
        }
    }
}
