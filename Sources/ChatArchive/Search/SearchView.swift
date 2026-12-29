import SwiftUI

/// The main window: search field and filters above, chats on the left, the conversation on the right.
struct SearchView: View {
    @Bindable var model: SearchModel
    let importAgain: () -> Void
    @FocusState private var searchIsFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            FilterBar(model: model, searchIsFocused: $searchIsFocused, importAgain: importAgain)
            Theme.hairline.frame(height: 1)
            HStack(spacing: 0) {
                ChatSidebar(model: model).frame(width: Theme.Size.sidebar)
                Theme.hairline.frame(width: 1)
                conversation.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.background)
        .background {
            Button("Search") { searchIsFocused = true }
                .keyboardShortcut("f")
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onAppear { searchIsFocused = true }
    }

    @ViewBuilder private var conversation: some View {
        // An empty view would take no space and let the sidebar drift to the middle.
        if model.rows.isEmpty, !model.failed {
            Theme.background
        } else if model.failed {
            Note("The archive could not be read").fixedSize()
        } else if let chat = model.openChat {
            ConversationView(model: model, chat: chat).id(chat.id)
        } else {
            Note("Choose a chat to read it").fixedSize()
        }
    }
}
