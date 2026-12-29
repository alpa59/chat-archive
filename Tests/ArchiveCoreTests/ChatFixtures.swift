import Foundation
@testable import ArchiveCore

/// Writes an invented ChatStorage.sqlite with the tables the spec lists.
struct ChatDatabase {
    static let tables: KeyValuePairs = [
        "ZWACHATSESSION": ["Z_PK", "ZCONTACTJID", "ZPARTNERNAME", "ZGROUPINFO"],
        "ZWAMESSAGE": [
            "Z_PK", "ZCHATSESSION", "ZGROUPMEMBER", "ZISFROMME", "ZMESSAGEDATE", "ZTEXT", "ZMESSAGETYPE", "ZSTANZAID",
        ],
        "ZWAGROUPMEMBER": ["Z_PK", "ZMEMBERJID", "ZCHATSESSION"],
        "ZWAMEDIAITEM": ["ZMESSAGE", "ZTITLE", "ZMEDIALOCALPATH", "ZMETADATA"],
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
        try database.execute("INSERT INTO ZWAMESSAGE VALUES (?, ?, ?, ?, ?, ?, ?, ?)", [
            .integer(id), chat.map { .integer($0) } ?? .null, member.map { .integer($0) } ?? .null,
            .integer(fromMe ? 1 : 0), date.map { .real($0) } ?? .null, text(body), .integer(type), text(stanzaID),
        ])
        if title != nil || file != nil || metadata != nil {
            try database.execute(
                "INSERT INTO ZWAMEDIAITEM VALUES (?, ?, ?, unhex(?))",
                [.integer(id), text(title), text(file), text(metadata)])
        }
    }

    private func text(_ value: String?) -> SQLiteValue { value.map { .text($0) } ?? .null }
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
