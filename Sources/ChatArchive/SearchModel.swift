import ArchiveCore
import SwiftUI

/// What the search window shows: chats on the left, one conversation on the right.
@MainActor @Observable
final class SearchModel {
    struct Row: Identifiable {
        let chat: ArchivedChat
        /// Hits, or all messages when there is no search.
        let count: Int
        let latestHit: ArchivedMessage?
        var id: Int64 { chat.id }
    }

    var text = ""
    var phoneID: Int64?
    var chatID: Int64?
    var fromDay: Date?
    /// The last day that counts.
    var toDay: Date?

    private(set) var phones: [ArchivedPhone] = []
    private(set) var chats: [ArchivedChat] = []
    private(set) var rows: [Row] = []
    /// The words the rows were found with. Empty when there is no search.
    private(set) var words: [String] = []

    private(set) var openChat: ArchivedChat?
    private(set) var messages: [ArchivedMessage] = []
    private(set) var currentHit: ArchivedMessage?
    /// The other end of a reply, after a click on it.
    private var jumpedTo: Int64?
    /// Changes when the conversation must scroll, to this message.
    private(set) var target: Target?
    private(set) var failed = false

    struct Target: Equatable {
        let message: Int64
        private let id = UUID()
    }

    @ObservationIgnored private let store: ArchiveStore
    @ObservationIgnored private var typing: Task<Void, Never>?
    /// Newest first, loaded as far back as needed.
    private var hits: [ArchivedMessage] = []
    private var hitCount = 0
    private var isLoading = false

    private static let page = 100

    init(store: ArchiveStore) { self.store = store }

    var hasFilter: Bool { phoneID != nil || chatID != nil || fromDay != nil || toDay != nil }

    /// Counted from the oldest, as they are read.
    var hitPosition: Int? {
        guard let currentHit, let index = hits.firstIndex(of: currentHit) else { return nil }
        return hitCount - index
    }

    var openChatHits: Int { hitCount }

    /// The message that stands out in the conversation.
    var marked: Int64? { jumpedTo ?? currentHit?.id }

    private var query: SearchQuery? { SearchQuery(text) }

    private var filter: SearchFilter {
        let calendar = Calendar.current
        return SearchFilter(
            phoneID: phoneID,
            chatID: chatID,
            from: fromDay.map(calendar.startOfDay),
            to: toDay.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) })
    }

    // MARK: - Chats

    /// After an import or a deletion.
    func reload() async {
        await attempt {
            phones = try await store.phones()
            chats = try await store.chats(phone: nil)
        }
        if let phoneID, !phones.contains(where: { $0.id == phoneID }) { self.phoneID = nil }
        if let chatID, !chats.contains(where: { $0.id == chatID }) { self.chatID = nil }
        await update()
    }

    /// Searches when typing has stopped for a moment.
    func textChanged() {
        typing?.cancel()
        typing = Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { await update() }
        }
    }

    func update() async {
        let query = query, filter = filter
        await attempt {
            let found: [Row] = if let query {
                try await store.search(query, filter: filter)
                    .map { Row(chat: $0.chat, count: $0.count, latestHit: $0.latest) }
            } else {
                chats.filter {
                    (filter.phoneID == nil || $0.phoneID == filter.phoneID)
                        && (filter.chatID == nil || $0.id == filter.chatID)
                }.map { Row(chat: $0, count: $0.messageCount, latestHit: nil) }
            }
            // Something newer was asked for meanwhile.
            guard query == self.query, filter == self.filter else { return }
            rows = found
            words = query?.words ?? []
            if let chat = openChat, !rows.contains(where: { $0.id == chat.id }) {
                closeChat()
            } else if let chat = openChat {
                await open(chat)
            }
        }
    }

    func clearFilters() {
        phoneID = nil
        chatID = nil
        fromDay = nil
        toDay = nil
    }

    /// Up and Down in the list.
    func move(by step: Int) async {
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == openChat?.id }.map { $0 + step } ?? 0
        await open(rows[min(max(index, 0), rows.count - 1)].chat)
    }

    // MARK: - Conversation

    /// At the newest hit, or at the end when there is no search.
    func open(_ chat: ArchivedChat) async {
        let row = rows.first { $0.id == chat.id }
        let query = query, filter = filter
        await attempt {
            var found: [ArchivedMessage] = []
            if let query, row?.latestHit != nil {
                found = try await store.hits(query, filter: filter, chat: chat.id, before: nil, limit: Self.page)
            }
            let page = try await store.messages(chat: chat.id, around: found.first?.id, limit: 2 * Self.page)
            guard query == self.query, filter == self.filter else { return }
            openChat = chat
            hits = found
            hitCount = found.isEmpty ? 0 : row?.count ?? 0
            currentHit = found.first
            jumpedTo = nil
            messages = page
            target = (found.first ?? page.last).map { Target(message: $0.id) }
        }
    }

    func closeChat() {
        openChat = nil
        messages = []
        hits = []
        hitCount = 0
        currentHit = nil
        jumpedTo = nil
        target = nil
    }

    func previousHit() async {
        guard let chat = openChat, let currentHit, let index = hits.firstIndex(of: currentHit) else { return }
        if index == hits.count - 1, hits.count < hitCount, let query {
            let filter = filter
            await attempt {
                let older = try await store.hits(
                    query, filter: filter, chat: chat.id, before: currentHit.id, limit: Self.page)
                if openChat?.id == chat.id, hits.last?.id == currentHit.id { hits += older }
            }
        }
        if hits.indices.contains(index + 1) { await go(to: hits[index + 1]) }
    }

    func nextHit() async {
        guard let currentHit, let index = hits.firstIndex(of: currentHit), index > 0 else { return }
        await go(to: hits[index - 1])
    }

    private func go(to hit: ArchivedMessage) async {
        guard await load(around: hit.id, in: hit.chatID) else { return }
        currentHit = hit
        jumpedTo = nil
        target = Target(message: hit.id)
    }

    /// From a reply to its original, or back.
    func jump(to message: LinkedMessage) async {
        guard let chat = openChat, await load(around: message.id, in: chat.id) else { return }
        jumpedTo = message.id
        target = Target(message: message.id)
    }

    /// False when another chat was opened meanwhile.
    private func load(around message: Int64, in chat: Int64) async -> Bool {
        if !messages.contains(where: { $0.id == message }) {
            await attempt {
                let page = try await store.messages(chat: chat, around: message, limit: 2 * Self.page)
                if openChat?.id == chat { messages = page }
            }
        }
        return openChat?.id == chat
    }

    func members(of chat: ArchivedChat) async -> [ArchivedMember] {
        var members: [ArchivedMember] = []
        await attempt { members = try await store.members(chat: chat.id) }
        return members
    }

    func loadEarlier() async {
        guard let first = messages.first else { return }
        await load { try await self.store.messages(chat: first.chatID, before: first.id, limit: Self.page) } add: {
            if self.messages.first?.id == first.id { self.messages.insert(contentsOf: $0, at: 0) }
        }
    }

    func loadLater() async {
        guard let last = messages.last else { return }
        await load { try await self.store.messages(chat: last.chatID, after: last.id, limit: Self.page) } add: {
            if self.messages.last?.id == last.id { self.messages += $0 }
        }
    }

    private func load(
        _ page: () async throws -> [ArchivedMessage], add: ([ArchivedMessage]) -> Void
    ) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await attempt { add(try await page()) }
    }

    // MARK: - Phones

    func messageCount(of phone: ArchivedPhone) -> Int {
        chats.filter { $0.phoneID == phone.id }.map(\.messageCount).reduce(0, +)
    }

    func deletePhone(_ phone: ArchivedPhone) async {
        await attempt { try await store.deletePhone(phone.id) }
        await reload()
    }

    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
            failed = false
        } catch {
            failed = true
        }
    }
}
