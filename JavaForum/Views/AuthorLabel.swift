import SwiftUI

struct AuthorPage: Hashable {
    let name: String
    let url: URL
}

extension EnvironmentValues {
    @Entry var forumSite: ForumSite = .primary
    @Entry var showAuthor: (AuthorPage) -> Void = { _ in }
}

struct AuthorLabel: View {
    let name: String
    let id: String?
    let avatar: URL?
    var owner = false
    var date: String?
    var size: CGFloat = 26
    var square = false
    var inlineDate = false
    @Environment(\.forumSite) private var site
    @Environment(\.showAuthor) private var showAuthor

    var body: some View {
        if let id, let url = site.authorTopics(id), !name.isEmpty {
            Button { showAuthor(AuthorPage(name: name, url: url)) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name)的主题")
                .accessibilityValue(date ?? "")
                .accessibilityIdentifier("author-\(id)")
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: size > 30 ? 10 : 6) {
            Avatar(name: name, url: avatar, owner: owner)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: square ? 0 : size / 2))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(name.isEmpty ? "匿名" : name)
                        .font(size > 30 ? .subheadline : .footnote)
                        .fontWeight(.semibold)
                        .foregroundStyle(size > 30 ? Color.primary : Color.accentColor)
                        .lineLimit(1)
                        .layoutPriority(inlineDate ? 0 : 1)
                    if owner {
                        Text("楼主").font(.caption2.bold()).foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.1), in: Capsule())
                    }
                    if inlineDate, let date, !date.isEmpty {
                        Text(date).font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.86).layoutPriority(1)
                    }
                }
                if !inlineDate, let date, !date.isEmpty {
                    Text(date).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

private struct Avatar: View {
    let name: String
    let url: URL?
    let owner: Bool
    @State private var image: UIImage?
    @Environment(ReadingSession.self) private var session
    private var automatic: Bool { session.settings.allowsDownloads(on: session.network) }
    private struct Load: Equatable {
        let url: URL?
        let automatic: Bool
    }

    private var tint: Color {
        if owner { return .accentColor }
        let options: [Color] = [.indigo, .brown, .purple, .blue, .pink]
        return options[name.utf8.reduce(0) { ($0 + Int($1)) % options.count }]
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(tint.opacity(0.14))
                Text(name.isEmpty ? "匿" : name.prefix(1).uppercased())
                    .font(.caption.bold()).foregroundStyle(tint)
            }
        }
        .task(id: Load(url: url, automatic: automatic)) {
            image = nil
            guard let url, let loaded = try? await session.settings.images.load(
                url, pixels: 120, site: session.site, useCache: session.settings.cacheEnabled,
                allowDownload: automatic),
                  !Task.isCancelled else { return }
            image = loaded.image
        }
    }
}
