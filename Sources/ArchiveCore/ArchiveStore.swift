import Foundation
import SQLite3

public enum ArchiveError: Error, Equatable {
    /// Written by a later version of the app.
    case newerVersion
}

/// The imported history, in one folder on this Mac. Dates are stored as seconds since 2001.
public actor ArchiveStore {
    let database: SQLiteDatabase

    public init(folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        database = try SQLiteDatabase(url: folder.appending(path: "Archive.sqlite"), readOnly: false)
        try Self.prepare(database)
    }

    private static func prepare(_ database: SQLiteDatabase) throws {
        var version: Int64 = 0
        try database.query("PRAGMA user_version") { version = $0.int(0) ?? 0 }
        guard version <= 4 else { throw ArchiveError.newerVersion }

        try database.execute("PRAGMA journal_mode = WAL")
        try database.execute("PRAGMA secure_delete = ON")
        try database.execute("PRAGMA foreign_keys = ON")
        if version == 4 { return }
        try database.transaction {
            if version == 0 { try createFirstTables(database) }
            if version == 1 { try database.execute("ALTER TABLE messages ADD COLUMN media TEXT") }
            if version < 3 { try addLinksAndMembers(database) }
            try database.execute("ALTER TABLE messages ADD COLUMN edited INTEGER NOT NULL DEFAULT 0")
            try database.execute("ALTER TABLE messages ADD COLUMN starred INTEGER NOT NULL DEFAULT 0")
            try database.execute("ALTER TABLE messages ADD COLUMN reactions TEXT")
            try database.execute("PRAGMA user_version = 4")
        }
    }

    private static func addLinksAndMembers(_ database: SQLiteDatabase) throws {
        try database.execute("ALTER TABLE messages ADD COLUMN reply_to TEXT")
        try database.execute("ALTER TABLE messages ADD COLUMN forwarded INTEGER NOT NULL DEFAULT 0")
        try database.execute(
            "CREATE INDEX messages_by_reply ON messages (chat_id, reply_to) WHERE reply_to IS NOT NULL")
        try database.execute("""
            CREATE TABLE members (
                chat_id INTEGER NOT NULL REFERENCES chats ON DELETE CASCADE, jid TEXT NOT NULL, name TEXT NOT NULL,
                PRIMARY KEY (chat_id, jid)) WITHOUT ROWID
            """)
    }

    /// The layout of version 2.
    private static func createFirstTables(_ database: SQLiteDatabase) throws {
        try database.execute("""
            CREATE TABLE phones (
                id INTEGER PRIMARY KEY, device_id TEXT NOT NULL, variant TEXT NOT NULL, name TEXT NOT NULL,
                last_import REAL NOT NULL, UNIQUE (device_id, variant))
            """)
        try database.execute("""
            CREATE TABLE chats (
                id INTEGER PRIMARY KEY, phone_id INTEGER NOT NULL REFERENCES phones ON DELETE CASCADE,
                jid TEXT NOT NULL, name TEXT NOT NULL, is_group INTEGER NOT NULL, UNIQUE (phone_id, jid))
            """)
        try database.execute("""
            CREATE TABLE messages (
                id INTEGER PRIMARY KEY, chat_id INTEGER NOT NULL REFERENCES chats ON DELETE CASCADE,
                key TEXT NOT NULL, sent_at REAL NOT NULL, is_from_me INTEGER NOT NULL, sender TEXT,
                kind TEXT NOT NULL, text TEXT, media TEXT, UNIQUE (chat_id, key))
            """)
        try database.execute("CREATE INDEX messages_by_date ON messages (chat_id, sent_at, id)")
        try database.execute(
            "CREATE VIRTUAL TABLE message_text USING fts5(body, tokenize = 'unicode61 remove_diacritics 0')")
    }

    // MARK: - Browse

    public func phones() throws -> [ArchivedPhone] {
        var phones: [ArchivedPhone] = []
        try database.query("SELECT id, device_id, name, variant, last_import FROM phones ORDER BY name, id") { row in
            phones.append(ArchivedPhone(
                id: row.int(0) ?? 0,
                deviceID: row.text(1) ?? "",
                name: row.text(2) ?? "",
                variant: row.text(3).flatMap(WhatsAppVariant.init) ?? .personal,
                lastImport: Date(timeIntervalSinceReferenceDate: row.double(4) ?? 0)
            ))
        }
        return phones
    }

    /// Latest first. Nil means every phone.
    public func chats(phone: Int64?) throws -> [ArchivedChat] {
        var chats: [ArchivedChat] = []
        try database.query("""
            SELECT c.id, c.phone_id, c.jid, c.name, c.is_group, count(m.id), max(m.sent_at)
            FROM chats c LEFT JOIN messages m ON m.chat_id = c.id
            WHERE ?1 IS NULL OR c.phone_id = ?1
            GROUP BY c.id ORDER BY max(m.sent_at) DESC, c.id
            """, [phone.map { .integer($0) } ?? .null]
        ) { chats.append(Self.chat($0)) }
        return chats
    }

    public func importedChats(deviceID: String, variant: WhatsAppVariant) throws -> Set<String> {
        var jids: Set<String> = []
        try database.query("""
            SELECT c.jid FROM chats c JOIN phones p ON p.id = c.phone_id WHERE p.device_id = ? AND p.variant = ?
            """, [.text(deviceID), .text(variant.rawValue)]
        ) { if let jid = $0.text(0) { jids.insert(jid) } }
        return jids
    }

    /// Oldest first, with the message in the middle, or the end of the chat when it is nil.
    public func messages(chat: Int64, around message: Int64?, limit: Int) throws -> [ArchivedMessage] {
        guard let message else {
            return try linked(read(
                "WHERE chat_id = ? ORDER BY sent_at DESC, id DESC LIMIT ?",
                [.integer(chat), .integer(Int64(limit))]
            ).reversed())
        }
        let earlier = try messages(chat: chat, before: message, limit: limit / 2)
        let rest = try read("""
            WHERE chat_id = ? AND (sent_at, id) >= (SELECT sent_at, id FROM messages WHERE id = ?)
            ORDER BY sent_at, id LIMIT ?
            """, [.integer(chat), .integer(message), .integer(Int64(limit - limit / 2))])
        return try earlier + linked(rest)
    }

    public func messages(chat: Int64, before message: Int64, limit: Int) throws -> [ArchivedMessage] {
        try linked(read("""
            WHERE chat_id = ? AND (sent_at, id) < (SELECT sent_at, id FROM messages WHERE id = ?)
            ORDER BY sent_at DESC, id DESC LIMIT ?
            """, [.integer(chat), .integer(message), .integer(Int64(limit))]).reversed())
    }

    public func messages(chat: Int64, after message: Int64, limit: Int) throws -> [ArchivedMessage] {
        try linked(read("""
            WHERE chat_id = ? AND (sent_at, id) > (SELECT sent_at, id FROM messages WHERE id = ?)
            ORDER BY sent_at, id LIMIT ?
            """, [.integer(chat), .integer(message), .integer(Int64(limit))]))
    }

    /// Adds what each message answers and what answers it. A key starts with WhatsApp's ID and a space.
    /// The + keeps SQLite on messages_by_reply. By date it would go through the whole chat for each message.
    private func linked(_ messages: [ArchivedMessage]) throws -> [ArchivedMessage] {
        try messages.map { message in
            var message = message
            if let id = message.replyTo {
                message.original = try read(
                    "WHERE chat_id = ? AND key >= ? AND key < ? ORDER BY key LIMIT 1",
                    [.integer(message.chatID), .text(id + " "), .text(id + "!")]).first.map(LinkedMessage.init)
            }
            message.answers = try read("""
                WHERE chat_id = ? AND reply_to = (SELECT substr(key, 1, instr(key, ' ') - 1) FROM messages WHERE id = ?)
                ORDER BY +sent_at, id
                """, [.integer(message.chatID), .integer(message.id)]).map(LinkedMessage.init)
            return message
        }
    }

    /// By name, those with only a number last.
    public func members(chat: Int64) throws -> [ArchivedMember] {
        var members: [ArchivedMember] = []
        try database.query(
            "SELECT jid, name FROM members WHERE chat_id = ? ORDER BY name LIKE '+%', name COLLATE NOCASE, jid",
            [.integer(chat)]
        ) { members.append(ArchivedMember(jid: $0.text(0) ?? "", name: $0.text(1) ?? "")) }
        return members
    }

    /// `clause` is one of this module's own constants, never input.
    func read(_ clause: String, _ values: [SQLiteValue]) throws -> [ArchivedMessage] {
        var messages: [ArchivedMessage] = []
        try database.query(
            """
            SELECT id, chat_id, sent_at, is_from_me, sender, kind, text, media, reply_to, forwarded, edited, starred, reactions
            FROM messages \(clause)
            """,
            values
        ) { row in
            messages.append(ArchivedMessage(
                id: row.int(0) ?? 0,
                chatID: row.int(1) ?? 0,
                sentAt: Date(timeIntervalSinceReferenceDate: row.double(2) ?? 0),
                isFromMe: row.int(3) == 1,
                senderName: row.text(4),
                kind: row.text(5).flatMap(MessageKind.init) ?? .unsupported,
                text: row.text(6),
                media: row.text(7).flatMap { try? JSONDecoder().decode(MediaFile.self, from: Data($0.utf8)) },
                replyTo: row.text(8),
                isForwarded: row.int(9) == 1,
                isEdited: row.int(10) == 1,
                isStarred: row.int(11) == 1,
                reactions: row.text(12)
            ))
        }
        return messages
    }

    static func chat(_ row: SQLiteRow) -> ArchivedChat {
        ArchivedChat(
            id: row.int(0) ?? 0,
            phoneID: row.int(1) ?? 0,
            jid: row.text(2) ?? "",
            name: row.text(3) ?? "",
            isGroup: row.int(4) == 1,
            messageCount: Int(row.int(5) ?? 0),
            lastMessageAt: row.double(6).map(Date.init(timeIntervalSinceReferenceDate:))
        )
    }

    // MARK: - Change

    /// All or nothing. `read` delivers a source's messages one by one; when it throws, the archive stays as it was.
    public func importMessages(
        from backup: BackupInfo,
        sources: [ImportSource],
        read: sending (ImportSource, (SourceMessage) throws -> Void) throws -> ReadSummary
    ) throws -> (ImportCounts, ReadSummary) {
        var counts = ImportCounts()
        var summary = ReadSummary()
        try database.transaction {
            for source in sources {
                let chatIDs = try saveChats(of: source, from: backup, counts: &counts)
                summary += try read(source) { message in
                    guard let chat = chatIDs[message.chatJID] else {
                        throw ImportError.unreadable(code: SQLITE_MISUSE)
                    }
                    try self.save(message, chat: chat, files: source.files, counts: &counts)
                }
            }
        }
        return (counts, summary)
    }

    private func saveChats(
        of source: ImportSource, from backup: BackupInfo, counts: inout ImportCounts
    ) throws -> [String: Int64] {
        let phone = try id("""
            INSERT INTO phones (device_id, variant, name, last_import) VALUES (?, ?, ?, ?)
            ON CONFLICT DO UPDATE SET name = excluded.name, last_import = excluded.last_import RETURNING id
            """, [
                .text(backup.deviceID), .text(source.variant.rawValue), .text(backup.deviceName),
                .real(Date.now.timeIntervalSinceReferenceDate),
            ])
        var chatIDs: [String: Int64] = [:]
        for chat in source.chats {
            let id = try id("""
                INSERT INTO chats (phone_id, jid, name, is_group) VALUES (?, ?, ?, ?)
                ON CONFLICT DO UPDATE SET name = excluded.name, is_group = excluded.is_group RETURNING id
                """, [.integer(phone), .text(chat.jid), .text(chat.name), .integer(chat.isGroup ? 1 : 0)])
            chatIDs[chat.jid] = id
            if chat.members.isEmpty { continue }
            try database.execute("DELETE FROM members WHERE chat_id = ?", [.integer(id)])
            for member in chat.members {
                try database.execute(
                    "INSERT INTO members (chat_id, jid, name) VALUES (?, ?, ?)",
                    [.integer(id), .text(member.jid), .text(member.name)])
            }
            counts.members += chat.members.count
        }
        return chatIDs
    }

    public func deletePhone(_ id: Int64) throws {
        try database.transaction {
            try database.execute("""
                DELETE FROM message_text WHERE rowid IN (
                    SELECT m.id FROM messages m JOIN chats c ON c.id = m.chat_id WHERE c.phone_id = ?)
                """, [.integer(id)])
            try database.execute("DELETE FROM phones WHERE id = ?", [.integer(id)])
        }
        // Without these the deleted words stay readable in the index, in free pages and in the log.
        try database.execute("INSERT INTO message_text (message_text) VALUES ('rebuild')")
        try database.execute("VACUUM")
        try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    private func save(
        _ message: SourceMessage, chat: Int64, files: BackupFiles?, counts: inout ImportCounts
    ) throws {
        let existing = try self.read(
            "WHERE chat_id = ? AND key = ?", [.integer(chat), .text(message.key)]).first
        let found = message.mediaPath.flatMap { files?.media($0) }
        if found == nil, message.kind.hasFile { counts.filesMissing += 1 }
        let media = message.kind == .deleted ? nil : found ?? existing?.media
        if let existing {
            if existing.sentAt == message.sentAt, existing.senderName == message.senderName,
               existing.kind == message.kind, existing.text == message.text, existing.media == media,
               existing.replyTo == message.replyTo, existing.isForwarded == message.isForwarded,
               existing.isEdited == message.isEdited, existing.isStarred == message.isStarred,
               existing.reactions == message.reactions {
                counts.unchanged += 1
                return
            }
            try database.execute("DELETE FROM message_text WHERE rowid = ?", [.integer(existing.id)])
            counts.updated += 1
        } else {
            counts.added += 1
        }
        let id = try id("""
            INSERT INTO messages (chat_id, key, sent_at, is_from_me, sender, kind, text, media, reply_to, forwarded, edited,
                starred, reactions)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT DO UPDATE SET sent_at = excluded.sent_at, sender = excluded.sender, kind = excluded.kind,
                text = excluded.text, media = excluded.media, reply_to = excluded.reply_to,
                forwarded = excluded.forwarded, edited = excluded.edited, starred = excluded.starred,
                reactions = excluded.reactions RETURNING id
            """, [
                .integer(chat), .text(message.key), .real(message.sentAt.timeIntervalSinceReferenceDate),
                .integer(message.isFromMe ? 1 : 0), message.senderName.map { .text($0) } ?? .null,
                .text(message.kind.rawValue), message.text.map { .text($0) } ?? .null,
                try media.map { .text(String(decoding: try JSONEncoder().encode($0), as: UTF8.self)) } ?? .null,
                message.replyTo.map { .text($0) } ?? .null, .integer(message.isForwarded ? 1 : 0),
                .integer(message.isEdited ? 1 : 0), .integer(message.isStarred ? 1 : 0),
                message.reactions.map { .text($0) } ?? .null,
            ])
        if let text = message.text {
            try database.execute(
                "INSERT INTO message_text (rowid, body) VALUES (?, ?)",
                [.integer(id), .text(TextFolding.fold(text))])
        }
    }

    private func id(_ sql: String, _ values: [SQLiteValue]) throws -> Int64 {
        var id: Int64?
        try database.query(sql, values) { id = $0.int(0) }
        guard let id else { throw ImportError.unreadable(code: SQLITE_INTERNAL) }
        return id
    }
}
