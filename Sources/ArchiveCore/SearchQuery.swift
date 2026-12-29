import Foundation

public struct SearchFilter: Equatable, Sendable {
    public var phoneID: Int64?
    public var chatID: Int64?
    public var from: Date?
    /// Exclusive.
    public var to: Date?

    public init(phoneID: Int64? = nil, chatID: Int64? = nil, from: Date? = nil, to: Date? = nil) {
        self.phoneID = phoneID
        self.chatID = chatID
        self.from = from
        self.to = to
    }
}

public struct SearchQuery: Equatable, Sendable {
    /// Folded, letters and digits only.
    public let words: [String]

    /// Nil when there is nothing to search for.
    public init?(_ text: String) {
        words = TextFolding.fold(text).split { !TextFolding.isWordCharacter($0) }.map(String.init)
        if words.isEmpty { return nil }
    }

    /// The table to search, called `found`, and the condition on it, with its values from number `first`.
    fileprivate func condition(first: Int) -> (table: String, sql: String, values: [SQLiteValue]) {
        if words.contains(where: TextFolding.hasNoSpaces) {
            // Straight from the index's own content table: LIKE on message_text takes over a second in 500,000 messages.
            let sql = words.indices.map { "instr(found.c0, ?\(first + $0)) > 0" }
            return ("message_text_content AS found", sql.joined(separator: " AND "), words.map { .text($0) })
        }
        let expression = words.map { "\"\($0)\"" }.joined(separator: " ") + "*"
        return ("message_text AS found", "found.message_text MATCH ?\(first)", [.text(expression)])
    }
}

public struct ChatHits: Identifiable, Equatable, Sendable {
    public let chat: ArchivedChat
    public let count: Int
    public let latest: ArchivedMessage
    public var id: Int64 { chat.id }
}

extension ArchiveStore {
    /// One entry per chat, the one with the newest hit first.
    public func search(_ query: SearchQuery, filter: SearchFilter) throws -> [ChatHits] {
        let condition = query.condition(first: 5)
        var found: [(chat: Int64, count: Int, latest: Int64)] = []
        try database.query("""
            SELECT m.chat_id, count(*), m.id, max(m.sent_at)
            FROM \(condition.table) CROSS JOIN messages m ON m.id = found.rowid JOIN chats c ON c.id = m.chat_id
            WHERE \(condition.sql) AND \(Self.filterCondition)
            GROUP BY m.chat_id ORDER BY max(m.sent_at) DESC
            """, Self.values(of: filter) + condition.values
        ) { found.append(($0.int(0) ?? 0, Int($0.int(1) ?? 0), $0.int(2) ?? 0)) }
        if found.isEmpty { return [] }

        let chats = Dictionary(uniqueKeysWithValues: try chats(phone: filter.phoneID).map { ($0.id, $0) })
        return try found.compactMap { hit in
            guard let chat = chats[hit.chat],
                  let latest = try read("WHERE id = ?", [.integer(hit.latest)]).first else { return nil }
            return ChatHits(chat: chat, count: hit.count, latest: latest)
        }
    }

    /// Newest first. `before` is the last hit of the page already shown.
    public func hits(
        _ query: SearchQuery, filter: SearchFilter, chat: Int64, before: Int64?, limit: Int
    ) throws -> [ArchivedMessage] {
        var filter = filter
        filter.chatID = chat
        let condition = query.condition(first: 7)
        return try read("""
            WHERE id IN (
                SELECT m.id FROM \(condition.table)
                CROSS JOIN messages m ON m.id = found.rowid JOIN chats c ON c.id = m.chat_id
                WHERE \(condition.sql) AND \(Self.filterCondition))
            AND (?5 IS NULL OR (sent_at, id) < (SELECT sent_at, id FROM messages WHERE id = ?5))
            ORDER BY sent_at DESC, id DESC LIMIT ?6
            """, Self.values(of: filter) + [before.map { .integer($0) } ?? .null, .integer(Int64(limit))]
                + condition.values)
    }

    private static let filterCondition = """
        (?1 IS NULL OR c.phone_id = ?1) AND (?2 IS NULL OR m.chat_id = ?2)
        AND (?3 IS NULL OR m.sent_at >= ?3) AND (?4 IS NULL OR m.sent_at < ?4)
        """

    private static func values(of filter: SearchFilter) -> [SQLiteValue] {
        [
            filter.phoneID.map { .integer($0) } ?? .null,
            filter.chatID.map { .integer($0) } ?? .null,
            filter.from.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null,
            filter.to.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null,
        ]
    }
}
