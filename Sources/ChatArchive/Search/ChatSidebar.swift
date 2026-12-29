import SwiftUI

/// Name and count per chat. Up and Down move through it.
struct ChatSidebar: View {
    let model: SearchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: summary)
                .font(Theme.stamp)
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, Theme.Space.page)
                .frame(height: Theme.Size.chatRow)
            if model.rows.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.medium) {
                    Note("No messages found")
                    if model.hasFilter {
                        Button("Clear filters") {
                            model.clearFilters()
                            Task { await model.update() }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                Spacer()
            } else {
                list
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.raised)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        ChatRow(row: row, isOpen: row.id == model.openChat?.id) { Task { await model.open(row.chat) } }
                    }
                }
                .padding(.horizontal, Theme.Space.medium)
                .padding(.bottom, Theme.Space.medium)
            }
            .focusable()
            .focusEffectDisabled(model.openChat != nil)
            .onKeyPress(.upArrow) { move(by: -1) }
            .onKeyPress(.downArrow) { move(by: 1) }
            .onChange(of: model.openChat?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func move(by step: Int) -> KeyPress.Result {
        Task { await model.move(by: step) }
        return .handled
    }

    private var summary: String {
        let chats = model.rows.count == 1 ? "1 chat" : "\(model.rows.count.formatted()) chats"
        if model.words.isEmpty { return chats }
        return "\(model.rows.map(\.count).reduce(0, +).formatted()) in \(chats)"
    }
}

private struct ChatRow: View {
    let row: SearchModel.Row
    let isOpen: Bool
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: Theme.Space.small) {
                Text(verbatim: row.chat.name)
                    .font(isOpen ? Theme.bodyMedium : Theme.body)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: row.count.formatted()).font(Theme.stamp).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, Theme.Space.medium)
            .frame(height: Theme.Size.chatRow)
            .background(
                isOpen ? Theme.hairline : isHovered ? Theme.hairline.opacity(0.5) : .clear,
                in: .rect(cornerRadius: Theme.Size.controlRadius))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(row.chat.name), \(row.count.formatted()) messages")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}
