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
        59: .call,
    ]
    private static let pollVote: Int64 = 66
    /// Text from a business template.
    private static let template: Int64 = 19
    private static let statusChat = "status@broadcast"
    /// Not a JID, so it cannot be a real chat.
    private static let lostChat = "none"
    private static let specialChats = [statusChat: "Status updates", lostChat: "Messages without a chat"]

    private let database: SQLiteDatabase
    private var contactNames: [String: String] = [:]
    private var chatNames: [String: String] = [:]
    private var pushNames: [String: String] = [:]
    /// The JID with the phone number, by hidden ID.
    private var numberJIDs: [String: String] = [:]
    /// By ID.
    private var calls: [String: Call] = [:]
    /// Those without an ID.
    private var otherCalls: [Call] = []
    private var columns: [String: Set<String>] = [:]

    public init(_ files: ExtractedDatabases) throws {
        // Writable, because SQLite cannot open a WAL database read-only without its -shm file. This is our own copy.
        database = try SQLiteDatabase(url: files.chats, readOnly: false)
        var missing: [String] = []
        for (table, columns) in Self.layout {
            missing += try Self.missing(columns, of: table, in: database)
        }

        for table in ["ZWAMESSAGE", "ZWAMEDIAITEM", "ZWAGROUPMEMBER", "ZWAMESSAGEINFO"] {
            columns[table] = try database.columns(of: table)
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
        if let url = files.calls {
            do { try readCalls(SQLiteDatabase(url: url, readOnly: false)) } catch { (calls, otherCalls) = ([:], []) }
        }
    }

    /// For the columns that are not in `layout`. Without them the chats can still be imported, only with less in them.
    private func hasColumn(_ table: String, _ column: String) -> Bool { columns[table]?.contains(column) == true }

    /// Latest first, then status updates and messages without a chat. Chats without messages are left out.
    public func chats() throws -> [SourceChat] {
        let members = try self.members()
        var chats: [SourceChat] = []
        var special: [String: SourceChat] = [:]
        try database.query("""
            SELECT s.ZCONTACTJID, max(s.ZGROUPINFO IS NOT NULL), count(*), max(m.ZMESSAGEDATE)
            FROM ZWAMESSAGE m LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            WHERE m.ZMESSAGETYPE IS NOT ?
            GROUP BY s.ZCONTACTJID ORDER BY max(m.ZMESSAGEDATE) DESC
            """, [.integer(Self.pollVote)]
        ) { row in
            let jid = Self.chatID(row.text(0))
            let count = Int(row.int(2) ?? 0)
            let last = row.double(3).map(Date.init(timeIntervalSinceReferenceDate:))
            if let name = Self.specialChats[jid] {
                // The latest comes first, so its date stays.
                special[jid] = SourceChat(
                    jid: jid, name: name, isGroup: false, messageCount: count + (special[jid]?.messageCount ?? 0),
                    lastMessageAt: special[jid]?.lastMessageAt ?? last)
                return
            }
            let isGroup = row.int(1) == 1
            chats.append(SourceChat(
                jid: jid,
                name: isGroup ? chatNames[jid] ?? "Unnamed group" : name(of: jid),
                isGroup: isGroup,
                messageCount: count,
                lastMessageAt: last,
                members: members[jid] ?? []
            ))
        }
        return chats + [Self.statusChat, Self.lostChat].compactMap { special[$0] }
    }

    /// By the group's JID.
    private func members() throws -> [String: [SourceMember]] {
        guard hasColumn("ZWAGROUPMEMBER", "ZCHATSESSION") else { return [:] }
        var members: [String: [SourceMember]] = [:]
        var seen: Set<[String]> = []
        try database.query("""
            SELECT s.ZCONTACTJID, g.ZMEMBERJID
            FROM ZWAGROUPMEMBER g JOIN ZWACHATSESSION s ON s.Z_PK = g.ZCHATSESSION
            WHERE s.ZGROUPINFO IS NOT NULL ORDER BY g.Z_PK
            """
        ) { row in
            guard let group = row.text(0), let member = Self.nonEmpty(row.text(1)) else { return }
            let jid = numberJIDs[member] ?? member
            guard seen.insert([group, jid]).inserted else { return }
            members[group, default: []].append(SourceMember(jid: jid, name: name(of: member)))
        }
        return members
    }

    /// Counts the rows of the chosen chats, and those of status updates and without a chat when these are not chosen.
    public func messages(in chats: Set<String>, each: (SourceMessage) throws -> Void) throws -> ReadSummary {
        var summary = ReadSummary()
        var timesSeen: [String: Int] = [:]
        var chatsSeen: Set<String> = []
        var callsSeen: Set<String> = []
        func item(_ column: String) -> String { hasColumn("ZWAMEDIAITEM", column) ? "max(\(column))" : "NULL" }
        func message(_ column: String) -> String { hasColumn("ZWAMESSAGE", column) ? "m.\(column)" : "NULL" }
        let hasReceipts = hasColumn("ZWAMESSAGE", "ZMESSAGEINFO") && hasColumn("ZWAMESSAGEINFO", "ZRECEIPTINFO")

        try database.query("""
            SELECT s.ZCONTACTJID, s.ZGROUPINFO IS NOT NULL, g.ZMEMBERJID, m.ZISFROMME, m.ZMESSAGEDATE,
                m.ZTEXT, m.ZMESSAGETYPE, m.ZSTANZAID, i.title, i.path, i.metadata,
                \(message("ZFROMJID")), \(message("ZSTARRED")), \(message("ZPUSHNAME")),
                \(hasReceipts ? "r.ZRECEIPTINFO" : "NULL"), i.names, i.cards, i.latitude, i.longitude
            FROM ZWAMESSAGE m
            LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
            \(hasReceipts ? "LEFT JOIN ZWAMESSAGEINFO r ON r.Z_PK = m.ZMESSAGEINFO" : "")
            LEFT JOIN (
                SELECT ZMESSAGE, max(ZTITLE) AS title, max(ZMEDIALOCALPATH) AS path, \(item("ZMETADATA")) AS metadata,
                    \(item("ZVCARDNAME")) AS names, \(item("ZVCARDSTRING")) AS cards,
                    \(item("ZLATITUDE")) AS latitude, \(item("ZLONGITUDE")) AS longitude
                FROM ZWAMEDIAITEM GROUP BY ZMESSAGE) i
                ON i.ZMESSAGE = m.Z_PK
            ORDER BY m.Z_PK
            """
        ) { row in
            let chat = Self.chatID(row.text(0))
            chatsSeen.insert(chat)
            let stanza = Self.nonEmpty(row.text(7))
            let call = stanza.flatMap { calls[$0] }
            if let stanza, call != nil { callsSeen.insert(stanza) }
            guard chats.contains(chat) else {
                if Self.specialChats[chat] == nil { return }
                summary.read += 1
                if chat == Self.statusChat { summary.statusUpdates += 1 } else { summary.withoutChat += 1 }
                return
            }
            summary.read += 1

            let type = row.int(6) ?? -1
            if type == Self.pollVote {
                summary.pollVotes += 1
                return
            }
            let kind = call == nil ? Self.kinds[type] ?? .unsupported : .call
            if kind == .unsupported { summary.unknownTypes[Int(type), default: 0] += 1 }

            let isGroup = row.int(1) == 1
            let isFromMe = row.int(3) == 1
            let sender: String? = if isFromMe {
                nil
            } else if Self.specialChats[chat] != nil {
                row.text(2) ?? Self.person(row.text(11)) ?? Self.person(row.text(0))
            } else {
                isGroup ? row.text(2) : chat
            }
            let text = Self.nonEmpty(row.text(5)) ?? Self.nonEmpty(row.text(8))

            var key = Self.key(
                stanza: stanza, isFromMe: isFromMe, sender: sender, date: row.double(4), type: type, text: text)
            let times = timesSeen["\(chat) \(key)", default: 0] + 1
            timesSeen["\(chat) \(key)"] = times
            if times > 1 { key += " #\(times)" }

            var message = SourceMessage(
                key: key,
                chatJID: chat,
                sentAt: row.double(4).map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date(timeIntervalSince1970: 0),
                isFromMe: isFromMe,
                senderName: senderName(sender, isFromMe: isFromMe, kind: kind),
                kind: kind,
                text: call.map { $0.words(isFromMe: isFromMe) }
                    ?? shown(text, kind: kind, type: type, row: row, summary: &summary),
                mediaPath: Self.path(row.text(9)))
            if kind == .call { summary.found[.calls, default: 0] += 1 }
            if ![.deleted, .groupEvent, .system].contains(kind) { addMarks(to: &message, row: row, summary: &summary) }
            try each(message)
            summary.delivered += 1
        }

        for call in otherCalls + calls.filter({ !callsSeen.contains($0.key) }).values.sorted(by: { $0.date < $1.date }) {
            guard let chat = call.places.first(where: chatsSeen.contains) else {
                summary.callsWithoutChat += 1
                continue
            }
            guard chats.contains(chat) else { continue }
            let sender = call.isFromMe ? nil : chat.hasSuffix("@g.us") ? call.creator : chat
            let words = call.words(isFromMe: call.isFromMe)
            try each(SourceMessage(
                key: Self.key(
                    stanza: call.id, isFromMe: call.isFromMe, sender: "call", date: call.date, type: -1, text: words),
                chatJID: chat,
                sentAt: Date(timeIntervalSinceReferenceDate: call.date),
                isFromMe: call.isFromMe,
                senderName: senderName(sender, isFromMe: call.isFromMe, kind: .call),
                kind: .call,
                text: words))
            summary.read += 1
            summary.delivered += 1
            summary.found[.calls, default: 0] += 1
        }
        return summary
    }

    /// Replies, reactions and the like.
    private func addMarks(to message: inout SourceMessage, row: SQLiteRow, summary: inout ReadSummary) {
        (message.replyTo, message.isForwarded) = WhatsAppFormats.link(row.data(10))
        message.isStarred = row.int(12) == 1
        message.isEdited = message.kind == .text && WhatsAppFormats.isEdited(row.text(13))
        message.reactions = WhatsAppFormats.reactions(Protobuf(row.data(14)), name: name)
        for (extra, isFound) in [
            (Extra.replies, message.replyTo != nil), (.forwarded, message.isForwarded), (.starred, message.isStarred),
            (.edited, message.isEdited), (.reactions, message.reactions != nil),
        ] where isFound { summary.found[extra, default: 0] += 1 }
    }

    /// The text to show and search, put together where WhatsApp keeps it in other columns.
    private func shown(
        _ text: String?, kind: MessageKind, type: Int64, row: SQLiteRow, summary: inout ReadSummary
    ) -> String? {
        var extra: Extra?
        var built: String?
        switch kind {
        case .deleted: return nil
        case .groupEvent, .system: return text.flatMap { Self.isCode($0) ? nil : $0 }
        // The phone's call list no longer has it.
        case .call: return text ?? "Call"
        case .unsupported: return "Type \(type)" + (text.map { ": \($0)" } ?? "")
        case .poll: (extra, built) = (.polls, WhatsAppFormats.poll(Protobuf(row.data(14)), name: name))
        case .contact: (extra, built) = (.contacts, WhatsAppFormats.contacts(names: row.text(15), cards: row.text(16)))
        case .location: (extra, built) = (.places, Self.place(text, name: row.text(15), row.double(17), row.double(18)))
        case .text where type == Self.template && text == nil:
            (extra, built) = (.business, WhatsAppFormats.template(row.data(10)))
        default: break
        }
        if let extra, built != nil { summary.found[extra, default: 0] += 1 }
        return built ?? text
    }

    private static func place(_ text: String?, name: String?, _ latitude: Double?, _ longitude: Double?) -> String? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0 else { return nil }
        let name = nonEmpty(name)
        return [text, name == text ? nil : name, String(format: "%.5f, %.5f", latitude, longitude)]
            .compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: - Calls

    private struct Call {
        let id: String?
        let date: Double
        let outcome: Int64?
        let seconds: Double
        let isVideo: Bool?
        let isFromMe: Bool
        let creator: String?
        /// The chats it can belong to, best first.
        let places: [String]

        func words(isFromMe: Bool) -> String {
            WhatsAppFormats.call(isVideo: isVideo, isFromMe: isFromMe, outcome: outcome, seconds: seconds)
        }
    }

    /// The phone's call list. It is extra, so a layout the app does not know only leaves the calls out.
    private func readCalls(_ database: SQLiteDatabase) throws {
        let event = try database.columns(of: "ZWACDCALLEVENT")
        let group = try database.columns(of: "ZWAAGGREGATECALLEVENT")
        let people = try database.columns(of: "ZWACDCALLEVENTPARTICIPANT")
        guard event.isSuperset(of: ["ZDATE", "Z1CALLEVENTS"]), group.contains("Z_PK"),
              people.isSuperset(of: ["Z1PARTICIPANTS", "ZJIDSTRING"]) else { return }
        func e(_ column: String) -> String { event.contains(column) ? "e.\(column)" : "NULL" }
        func a(_ column: String) -> String { group.contains(column) ? "a.\(column)" : "NULL" }
        let hiddenIDs = Dictionary(numberJIDs.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        try database.query("""
            SELECT \(e("ZCALLIDSTRING")), e.ZDATE, \(e("ZOUTCOME")), \(e("ZDURATION")), \(a("ZVIDEO")), \(a("ZINCOMING")),
                \(e("ZGROUPCALLCREATORUSERJIDSTRING")), \(e("ZGROUPJIDSTRING")), p.jid
            FROM ZWACDCALLEVENT e
            LEFT JOIN ZWAAGGREGATECALLEVENT a ON a.Z_PK = e.Z1CALLEVENTS
            LEFT JOIN (
                SELECT Z1PARTICIPANTS, min(ZJIDSTRING) AS jid FROM ZWACDCALLEVENTPARTICIPANT
                GROUP BY Z1PARTICIPANTS HAVING count(DISTINCT ZJIDSTRING) = 1) p ON p.Z1PARTICIPANTS = e.Z1CALLEVENTS
            WHERE e.ZDATE IS NOT NULL ORDER BY e.ZDATE
            """
        ) { row in
            let place = Self.nonEmpty(row.text(7)) ?? Self.nonEmpty(row.text(8))
            let call = Call(
                id: Self.nonEmpty(row.text(0)), date: row.double(1) ?? 0, outcome: row.int(2), seconds: row.double(3) ?? 0,
                isVideo: row.int(4).map { $0 == 1 }, isFromMe: row.int(5) == 0, creator: Self.nonEmpty(row.text(6)),
                places: place.map { [$0, numberJIDs[$0], hiddenIDs[$0]].compactMap { $0 } } ?? [])
            if let id = call.id { calls[id] = call } else { otherCalls.append(call) }
        }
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
                let hidden = id.contains("@") ? id : id + "@lid"
                contactNames[hidden] = name
                if let id = Self.nonEmpty(row.text(0)) {
                    numberJIDs[hidden] = id.contains("@") ? id : id + "@s.whatsapp.net"
                }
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
        return [.groupEvent, .system, .call].contains(kind) ? nil : "Unknown member"
    }

    // MARK: - Values

    private static func missing(
        _ columns: [String], of table: String, in database: SQLiteDatabase
    ) throws -> [String] {
        let found = try database.columns(of: table)
        return columns.filter { !found.contains($0) }.map { "\(table).\($0)" }.sorted()
    }

    /// Status updates are one chat, and so are messages without a chat.
    private static func chatID(_ jid: String?) -> String {
        guard let jid else { return lostChat }
        return jid.hasSuffix("@status") ? statusChat : jid
    }

    /// Nil for groups and the like.
    private static func person(_ jid: String?) -> String? {
        guard let jid else { return nil }
        if jid.hasSuffix("@status") { return jid.replacing("@status", with: "@s.whatsapp.net") }
        return jid.hasSuffix("@s.whatsapp.net") || jid.hasSuffix("@lid") ? jid : nil
    }

    private static func key(
        stanza: String?, isFromMe: Bool, sender: String?, date: Double?, type: Int64, text: String?
    ) -> String {
        let origin = "\(isFromMe ? "out" : "in") \(sender ?? "")"
        if let stanza { return "\(stanza) \(origin)" }
        let content = "\(date ?? 0) \(origin) \(type) \(text ?? "")"
        return SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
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
