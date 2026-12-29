import Foundation
@testable import ArchiveCore

/// Writes an invented ChatStorage.sqlite with the tables the spec lists.
struct ChatDatabase {
    static let tables: KeyValuePairs = [
        "ZWACHATSESSION": ["Z_PK", "ZCONTACTJID", "ZPARTNERNAME", "ZGROUPINFO"],
        "ZWAMESSAGE": [
            "Z_PK", "ZCHATSESSION", "ZGROUPMEMBER", "ZISFROMME", "ZMESSAGEDATE", "ZTEXT", "ZMESSAGETYPE", "ZSTANZAID",
            "ZFROMJID", "ZSTARRED", "ZPUSHNAME", "ZMESSAGEINFO",
        ],
        "ZWAMESSAGEINFO": ["Z_PK", "ZRECEIPTINFO"],
        "ZWAGROUPMEMBER": ["Z_PK", "ZMEMBERJID", "ZCHATSESSION"],
        "ZWAMEDIAITEM": ["ZMESSAGE", "ZTITLE", "ZMEDIALOCALPATH", "ZMETADATA", "ZVCARDNAME", "ZVCARDSTRING", "ZLATITUDE", "ZLONGITUDE"],
        "ZWAPROFILEPUSHNAME": ["ZJID", "ZPUSHNAME"],
    ]

    let database: SQLiteDatabase

    /// `leavingOut` takes "TABLE" or "TABLE.COLUMN".
    init(at url: URL, leavingOut: Set<String> = []) throws {
        database = try SQLiteDatabase(url: url, readOnly: false)
        for (table, columns) in Self.tables where !leavingOut.contains(table) {
            let kept = columns.filter { !leavingOut.contains("\(table).\($0)") }
            try database.execute("CREATE TABLE \(table) (\(kept.joined(separator: ", ")))")
        }
    }

    func chat(_ id: Int64, _ jid: String?, name: String? = nil, isGroup: Bool = false) throws {
        try database.execute("INSERT INTO ZWACHATSESSION VALUES (?, ?, ?, ?)",
            [.integer(id), text(jid), text(name), isGroup ? .integer(1) : .null])
    }

    func member(_ id: Int64, _ jid: String, chat: Int64? = nil) throws {
        try database.execute("INSERT INTO ZWAGROUPMEMBER VALUES (?, ?, ?)",
            [.integer(id), .text(jid), chat.map { .integer($0) } ?? .null])
    }

    func pushName(_ jid: String, _ name: String) throws {
        try database.execute("INSERT INTO ZWAPROFILEPUSHNAME VALUES (?, ?)", [.text(jid), .text(name)])
    }

    /// `metadata` is in hexadecimal. `date` is in seconds since 2001, as WhatsApp stores it. The message ID is "ID<id>" unless given.
    func message(
        _ id: Int64, chat: Int64?, _ body: String? = nil, type: Int64 = 0, date: Double? = 0,
        fromMe: Bool = false, member: Int64? = nil, title: String? = nil, file: String? = nil, stanza: String?? = .none,
        metadata: String? = nil
    ) throws {
        let stanzaID: String? = if case .some(let given) = stanza { given } else { "ID\(id)" }
        try database.execute("""
            INSERT INTO ZWAMESSAGE (Z_PK, ZCHATSESSION, ZGROUPMEMBER, ZISFROMME, ZMESSAGEDATE, ZTEXT, ZMESSAGETYPE, ZSTANZAID)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, [
            .integer(id), chat.map { .integer($0) } ?? .null, member.map { .integer($0) } ?? .null,
            .integer(fromMe ? 1 : 0), date.map { .real($0) } ?? .null, text(body), .integer(type), text(stanzaID),
        ])
        if title != nil || file != nil || metadata != nil {
            try database.execute(
                "INSERT INTO ZWAMEDIAITEM (ZMESSAGE, ZTITLE, ZMEDIALOCALPATH, ZMETADATA) VALUES (?, ?, ?, unhex(?))",
                [.integer(id), text(title), text(file), text(metadata)])
        }
    }

    /// `receipt` is in hexadecimal.
    func receipt(_ message: Int64, _ receipt: String) throws {
        try database.execute("INSERT INTO ZWAMESSAGEINFO VALUES (?, unhex(?))", [.integer(1_000 + message), .text(receipt)])
        try database.execute(
            "UPDATE ZWAMESSAGE SET ZMESSAGEINFO = ? WHERE Z_PK = ?", [.integer(1_000 + message), .integer(message)])
    }

    private func text(_ value: String?) -> SQLiteValue { value.map { .text($0) } ?? .null }
}

/// Protobuf in hexadecimal, for the columns WhatsApp packs.
enum Packed {
    static func number(_ field: Int, _ value: Int) -> String { varint(field << 3) + varint(value) }
    static func message(_ field: Int, _ parts: String...) -> String {
        let content = parts.joined()
        return varint(field << 3 | 2) + varint(content.count / 2) + content
    }
    static func text(_ field: Int, _ text: String) -> String {
        message(field, text.utf8.map { String(format: "%02x", $0) }.joined())
    }
    private static func varint(_ value: Int) -> String {
        value < 128 ? String(format: "%02x", value) : String(format: "%02x", value & 127 | 128) + varint(value >> 7)
    }
}

/// Writes an invented CallHistory.sqlite.
struct CallsDatabase {
    let database: SQLiteDatabase

    init(at url: URL) throws {
        database = try SQLiteDatabase(url: url, readOnly: false)
        try database.execute("""
            CREATE TABLE ZWACDCALLEVENT (Z1CALLEVENTS, ZCALLIDSTRING, ZDATE, ZOUTCOME, ZDURATION, ZGROUPJIDSTRING,
                ZGROUPCALLCREATORUSERJIDSTRING)
            """)
        try database.execute("CREATE TABLE ZWAAGGREGATECALLEVENT (Z_PK, ZVIDEO, ZINCOMING)")
        try database.execute("CREATE TABLE ZWACDCALLEVENTPARTICIPANT (Z1PARTICIPANTS, ZJIDSTRING)")
    }

    func call(
        _ id: Int64, with jid: String, stanza: String?, date: Double = 0, outcome: Int64 = 0, seconds: Double = 0,
        isVideo: Bool = false, isIncoming: Bool = true, group: String? = nil
    ) throws {
        try database.execute("INSERT INTO ZWACDCALLEVENT VALUES (?, ?, ?, ?, ?, ?, ?)", [
            .integer(id), stanza.map { .text($0) } ?? .null, .real(date), .integer(outcome), .real(seconds),
            group.map { .text($0) } ?? .null, .text(jid),
        ])
        try database.execute("INSERT INTO ZWAAGGREGATECALLEVENT VALUES (?, ?, ?)",
            [.integer(id), .integer(isVideo ? 1 : 0), .integer(isIncoming ? 1 : 0)])
        try database.execute("INSERT INTO ZWACDCALLEVENTPARTICIPANT VALUES (?, ?)", [.integer(id), .text(jid)])
    }
}

struct ContactsDatabase {
    let database: SQLiteDatabase
    let hasHiddenIDs: Bool

    init(at url: URL, hasHiddenIDs: Bool = true) throws {
        database = try SQLiteDatabase(url: url, readOnly: false)
        self.hasHiddenIDs = hasHiddenIDs
        try database.execute(
            "CREATE TABLE ZWAADDRESSBOOKCONTACT (ZWHATSAPPID, ZFULLNAME\(hasHiddenIDs ? ", ZLID" : ""))")
    }

    func contact(_ id: String, _ name: String, hiddenID: String? = nil) throws {
        let values: [SQLiteValue] = [.text(id), .text(name)]
        if hasHiddenIDs {
            try database.execute("INSERT INTO ZWAADDRESSBOOKCONTACT VALUES (?, ?, ?)",
                values + [hiddenID.map { .text($0) } ?? .null])
        } else {
            try database.execute("INSERT INTO ZWAADDRESSBOOKCONTACT VALUES (?, ?)", values)
        }
    }
}
