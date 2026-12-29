import ArchiveCore
import SwiftUI

struct ConversationView: View {
    let model: SearchModel
    let chat: ArchivedChat
    @Environment(MediaLoader.self) private var media
    /// Follows the message at the top edge, which holds the place when earlier messages are added above it.
    @State private var position = ScrollPosition(idType: Int64.self)
    @State private var showsMembers = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Theme.hairline.frame(height: 1)
            if media.needsFolder {
                HStack(spacing: Theme.Space.small) {
                    Note("To show photos, choose the folder named Backup")
                    Button("Choose backup folder", action: media.chooseFolder)
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, Theme.Space.small)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.messages) { message in
                        MessageRow(
                            message: message, words: model.words, isMarked: message.id == model.marked,
                            jump: { linked in Task { await model.jump(to: linked) } })
                            .onAppear { loadMore(at: message) }
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, Theme.Space.small)
            }
            .scrollPosition($position, anchor: .top)
            .onChange(of: model.target, initial: true) { _, target in
                guard let target else { return }
                position.scrollTo(id: target.message, anchor: anchor)
            }
        }
    }

    /// A marked message goes in the middle, unless it is so long that its first lines would be out of sight.
    private var anchor: UnitPoint {
        guard let marked = model.messages.first(where: { $0.id == model.marked }) else { return .bottom }
        return (marked.text ?? "").count > 1_000 ? .top : .center
    }

    private var header: some View {
        HStack(spacing: Theme.Space.small) {
            Text(verbatim: chat.name)
                .font(Theme.title)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if let number = chat.phoneNumber, number != chat.name {
                Text(verbatim: number)
                    .font(Theme.stamp)
                    .foregroundStyle(Theme.secondary)
                    .textSelection(.enabled)
                    .fixedSize()
            }
            if chat.isGroup {
                Button("Members") { showsMembers = true }
                    .popover(isPresented: $showsMembers, arrowEdge: .bottom) { MembersView(model: model, chat: chat) }
            }
            Spacer()
            if let position = model.hitPosition {
                Text(verbatim: "\(position.formatted()) of \(model.openChatHits.formatted())")
                    .font(Theme.stamp)
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Hit \(position.formatted()) of \(model.openChatHits.formatted())")
                Button("Previous") { Task { await model.previousHit() } }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(position <= 1)
                Button("Next") { Task { await model.nextHit() } }
                    .keyboardShortcut("g")
                    .disabled(position >= model.openChatHits)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .frame(height: Theme.Size.chatRow)
    }

    private func loadMore(at message: ArchivedMessage) {
        if message.id == model.messages.first?.id { Task { await model.loadEarlier() } }
        if message.id == model.messages.last?.id { Task { await model.loadLater() } }
    }
}
