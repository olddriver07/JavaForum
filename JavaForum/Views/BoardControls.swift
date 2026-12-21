import SwiftUI

struct BoardControls: View {
    let board: ForumBoard
    let menu: BoardMenu?
    let filtered: Bool
    let switchBoard: (ForumBoard) -> Void
    let open: (URL) -> Void
    let reset: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(ForumBoard.allCases, id: \.self) { item in
                        Button {
                            if item != board { switchBoard(item) }
                        } label: {
                            if board == item { Label(item.name, systemImage: "checkmark") }
                            else { Text(item.name) }
                        }
                        .accessibilityIdentifier("board-\(item.rawValue)")
                    }
                    if filtered {
                        Divider()
                        Button("重置筛选和排序", systemImage: "arrow.counterclockwise", action: reset)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(board.name).font(.headline).foregroundStyle(.primary)
                        Image(systemName: "chevron.down.circle.fill").font(.footnote)
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(minHeight: 44)
                }
                .tint(.primary)
                .accessibilityIdentifier("board-switch")
                Spacer(minLength: 0)
                if let menu {
                    ForEach(menu.quick.indices, id: \.self) { index in
                        let item = menu.quick[index]
                        Button {
                            if item.selected { reset() } else { open(item.url) }
                        } label: {
                            Text(item.name)
                                .font(.subheadline.weight(item.selected ? .semibold : .regular))
                                .foregroundStyle(item.selected ? Color.accentColor : .primary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 5)
                                .background(item.selected ? Color.accentColor.opacity(0.13) : .clear, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("quick-\(index)")
                        .accessibilityAddTraits(item.selected ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 16)
            if let menu {
                HStack(spacing: 4) {
                    dropdown("分类", id: "category", options: menu.category)
                    dropdown("全部主题", id: "special", options: menu.special)
                    dropdown("全部时间", id: "time", options: menu.time)
                    dropdown("默认排序", id: "order", options: menu.order)
                    if filtered {
                        Button(action: reset) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.subheadline.weight(.medium))
                                .frame(width: 30, height: 40)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("重置筛选和排序")
                        .accessibilityIdentifier("board-reset")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 2)
            } else if filtered {
                Button("重置筛选和排序", action: reset).padding(.bottom, 8)
            }
            Divider()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .background(.bar)
    }

    private func dropdown(_ title: String, id: String, options: [BoardMenu.Choice]) -> some View {
        let index = options.firstIndex(where: \.selected) ?? 0
        let active = index > 0
        let current = active ? options[index].name : title
        return Menu {
            ForEach(options.indices, id: \.self) { i in
                let item = options[i]
                Button { open(item.url) } label: {
                    if index == i { Label(item.name, systemImage: "checkmark") }
                    else { Text(item.name) }
                }
                .accessibilityIdentifier("\(id)-\(i)")
            }
        } label: {
            HStack(spacing: 3) {
                Text(current).font(.footnote.weight(active ? .semibold : .regular))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(active ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8))
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .tint(active ? Color.accentColor : .primary)
        .disabled(options.isEmpty)
        .accessibilityIdentifier("board-\(id)")
    }
}
