import CryptoKit
import Foundation

/// Reads the working copies of WhatsApp's databases. Their layout is undocumented, see the spec.
public final class WhatsAppReader {
    private static let layout: KeyValuePairs = [
        "ZWACHATSESSION": ["Z_PK", "ZCONTACTJID", "ZPARTNERNAME", "ZGROUPINFO"],
        "ZWAMESSAGE": [
            "Z_PK", "ZCHATSESSION", "ZGROUPMEMBER", "ZISFROMME", "ZMESSAGEDATE", "ZTEXT", "ZMESSAGETYPE", "ZSTANZAID",
        ],
        "ZWAGROUPMEMBER": ["Z_PK", "ZMEMBERJID"],
        "ZWAMEDIAITEM": ["ZMESSAGE", "ZTITLE", "ZMEDIALOCALPATH"],
        "ZWAPROFILEPUSHNAME": ["ZJID", "ZPUSHNAME"],
    ]
    private static let kinds: [Int64: MessageKind] = [
        0: .text, 1: .photo, 2: .video, 3: .voice, 4: .contact, 5: .location, 6: .groupEvent, 7: .link,
        8: .document, 10: .system, 11: .gif, 14: .deleted, 15: .sticker, 19: .text, 28: .system, 46: .poll,
    ]
    private static let pollVote: Int64 = 66

    private let database: SQLiteDatabase
    private var contactNames: [String: String] = [:]
    private var chatNames: [String: String] = [:]
    private var pushNames: [String: String] = [:]

    public init(_ files: ExtractedDatabases) throws {
        // Writable, because SQLite cannot open a WAL database read-only without its -shm file. This is our own copy.
        database = try SQLiteDatabase(url: files.chats, readOnly: false)
        var missing: [String] = []
        for (table, columns) in Self.layout {
            missing += try Self.missing(columns, of: table, in: database)
        }

        var contacts: SQLiteDatabase?
        if let url = files.contacts {
            contacts = try SQLiteDatabase(url: url, readOnly: false)
            missing += try Self.missing(["ZWHATSAPPID", "ZFULLNAME"], of: "ZWAADDRESSBOOKCONTACT", in: contacts!)
        }
        guard missing.isEmpty else { throw ImportError.unfamiliarDatabase(missing: missing) }

        if let contacts { try readContacts(contacts) }
        try database.query("SELECT ZCONTACTJID, ZPARTNERNAME FROM ZWACHATSESSION") { row in
            if let jid = row.text(0), let name = Self.name(row.text(1)) { chatNames[jid] = name }
        }
        try database.query("SELECT ZJID, ZPUSHNAME FROM ZWAPROFILEPUSHNAME") { row in
            if let jid = row.text(0), let name = Self.name(row.text(1)) { pushNames[jid] = name }
        }
    }

    /// Latest first. Chats without messages are left out.
    public func chats() throws -> [SourceChat] {
        var chats: [SourceChat] = []
        try database.query("""
            SELECT s.ZCONTACTJID, max(s.ZGROUPINFO IS NOT NULL), count(*), max(m.ZMESSAGEDATE)
            FROM ZWACHATSESSION s JOIN ZWAMESSAGE m ON m.ZCHATSESSION = s.Z_PK
            WHERE s.ZCONTACTJID IS NOT NULL AND m.ZMESSAGETYPE IS NOT ?
            GROUP BY s.ZCONTACTJID ORDER BY max(m.ZMESSAGEDATE) DESC
            """, [.integer(Self.pollVote)]
        ) { row in
            guard let jid = row.text(0), !Self.isStatus(jid) else { return }
            let isGroup = row.int(1) == 1
            chats.append(SourceChat(
                jid: jid,
                name: isGroup ? chatNames[jid] ?? "Unnamed group" : name(of: jid),
                isGroup: isGroup,
                messageCount: Int(row.int(2) ?? 0),
                lastMessageAt: row.double(3).map(Date.init(timeIntervalSinceReferenceDate:))
            ))
        }
        return chats
    }

    /// Counts the rows of the chosen chats and those that belong to no chat or to status updates.
    public func messages(in chats: Set<String>, each: (SourceMessage) throws -> Void) throws -> ReadSummary {
        var summary = ReadSummary()
        var timesSeen: [String: Int] = [:]
        try database.query("""
            SELECT s.ZCONTACTJID, s.ZGROUPINFO IS NOT NULL, g.ZMEMBERJID, m.ZISFROMME, m.ZMESSAGEDATE,
                m.ZTEXT, m.ZMESSAGETYPE, m.ZSTANZAID, i.title, i.path
            FROM ZWAMESSAGE m
            LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
            LEFT JOIN (SELECT ZMESSAGE, max(ZTITLE) AS title, max(ZMEDIALOCALPATH) AS path FROM ZWAMEDIAITEM GROUP BY ZMESSAGE) i
                ON i.ZMESSAGE = m.Z_PK
            ORDER BY m.Z_PK
            """
        ) { row in
            guard let chat = row.text(0) else {
                summary.read += 1
                summary.withoutChat += 1
                return
            }
            if Self.isStatus(chat) {
                summary.read += 1
                summary.statusUpdates += 1
                return
            }
            guard chats.contains(chat) else { return }
            summary.read += 1

            let type = row.int(6) ?? -1
            if type == Self.pollVote {
                summary.pollVotes += 1
                return
            }
            let kind = Self.kinds[type] ?? .unsupported
            if kind == .unsupported { summary.unknownTypes[Int(type), default: 0] += 1 }

            let isGroup = row.int(1) == 1
            let isFromMe = row.int(3) == 1
            let sender = isFromMe ? nil : isGroup ? row.text(2) : chat
            let text = Self.nonEmpty(row.text(5)) ?? Self.nonEmpty(row.text(8))

            var key = Self.key(
                stanza: Self.nonEmpty(row.text(7)), isFromMe: isFromMe, sender: sender,
                date: row.double(4), type: type, text: text)
            let times = timesSeen["\(chat) \(key)", default: 0] + 1
            timesSeen["\(chat) \(key)"] = times
            if times > 1 { key += " #\(times)" }

            try each(SourceMessage(
                key: key,
                chatJID: chat,
                sentAt: row.double(4).map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date(timeIntervalSince1970: 0),
                isFromMe: isFromMe,
                senderName: senderName(sender, isFromMe: isFromMe, kind: kind),
                kind: kind,
                text: Self.shown(text, kind: kind),
                mediaPath: Self.path(row.text(9))
            ))
            summary.delivered += 1
        }
        return summary
    }

    // MARK: - Names

    private func readContacts(_ contacts: SQLiteDatabase) throws {
        let hasHiddenIDs = try contacts.columns(of: "ZWAADDRESSBOOKCONTACT").contains("ZLID")
        try contacts.query(
            "SELECT ZWHATSAPPID, ZFULLNAME, \(hasHiddenIDs ? "ZLID" : "NULL") FROM ZWAADDRESSBOOKCONTACT"
        ) { row in
            guard let name = Self.name(row.text(1)) else { return }
            if let id = Self.nonEmpty(row.text(0)) {
                contactNames[id.contains("@") ? id : id + "@s.whatsapp.net"] = name
            }
            if let id = Self.nonEmpty(row.text(2)) {
                contactNames[id.contains("@") ? id : id + "@lid"] = name
            }
        }
    }

    private func name(of jid: String) -> String {
        if let name = contactNames[jid] ?? chatNames[jid] ?? pushNames[jid] { return name }
        return Self.phoneNumber(of: jid) ?? "Unknown member"
    }

    static func phoneNumber(of jid: String) -> String? {
        let parts = jid.split(separator: "@")
        guard parts.count == 2, parts[1] == "s.whatsapp.net", parts[0].allSatisfy(\.isNumber) else { return nil }
        return "+\(parts[0])"
    }

    private func senderName(_ sender: String?, isFromMe: Bool, kind: MessageKind) -> String? {
        if isFromMe { return nil }
        if let sender { return name(of: sender) }
        return kind == .groupEvent || kind == .system ? nil : "Unknown member"
    }

    // MARK: - Values

    private static func missing(
        _ columns: [String], of table: String, in database: SQLiteDatabase
    ) throws -> [String] {
        let found = try database.columns(of: table)
        return columns.filter { !found.contains($0) }.map { "\(table).\($0)" }.sorted()
    }

    private static func isStatus(_ jid: String) -> Bool {
        jid == "status@broadcast" || jid.hasSuffix("@status")
    }

    private static func key(
        stanza: String?, isFromMe: Bool, sender: String?, date: Double?, type: Int64, text: String?
    ) -> String {
        let origin = "\(isFromMe ? "out" : "in") \(sender ?? "")"
        if let stanza { return "\(stanza) \(origin)" }
        let content = "\(date ?? 0) \(origin) \(type) \(text ?? "")"
        return SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func shown(_ text: String?, kind: MessageKind) -> String? {
        switch kind {
        case .deleted: nil
        case .groupEvent, .system: text.flatMap { isCode($0) ? nil : $0 }
        default: text
        }
    }

    /// Stored relative to the folder Message, which the backup's paths include.
    private static func path(_ stored: String?) -> String? {
        nonEmpty(stored).map { $0.hasPrefix("Message/") ? $0 : "Message/\($0.trimmingPrefix("/"))" }
    }

    /// Group events hold IDs, JSON or words like "admin_add" where other messages hold text.
    private static func isCode(_ text: String) -> Bool {
        text.hasPrefix("{") || text.hasPrefix("[")
            || ["@s.whatsapp.net", "@g.us", "@lid"].contains { text.contains($0) }
            || text.allSatisfy { ("a"..."z").contains($0) || $0 == "_" || $0.isNumber }
    }

    /// WhatsApp puts invisible direction marks around some names.
    private static func name(_ text: String?) -> String? {
        nonEmpty(text?.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{200E}\u{200F}"))))
    }

    private static func nonEmpty(_ text: String?) -> String? {
        text?.isEmpty == false ? text : nil
    }
}
