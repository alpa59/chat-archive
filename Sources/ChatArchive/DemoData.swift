import ArchiveCore
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Invented backups for `--demo`, so every screen can be seen without a phone.
/// `--demo <screen>` opens on one of the screens below.
enum DemoScreen: String {
    case connect, prepare, backUp, chooseChats, putBack
    case encrypted, wrongPassword, chatsMissing, noWhatsApp, unknownLayout, noSpace, unreadable
    case search
}

enum DemoData {
    static let phone = ConnectedPhone(usbSerial: "00008110000A1B2C3D4E5F60")
    static let pedro = "351911111111@s.whatsapp.net"

    static func makeBackup(in root: URL, encrypted: Bool = false) throws {
        let folder = root.appending(path: "00008110-000A1B2C3D4E5F60", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plists: [String: [String: Any]] = [
            "Info.plist": [
                "Device Name": "Sam's iPhone", "Product Version": "19.2",
                "Unique Identifier": "00008110-000A1B2C3D4E5F60",
            ],
            "Status.plist": ["SnapshotState": "finished", "Date": Date.now],
            "Manifest.plist": ["IsEncrypted": encrypted],
        ]
        for (name, values) in plists {
            try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
                .write(to: folder.appending(path: name))
        }

        let manifest = try SQLiteDatabase(url: folder.appending(path: "Manifest.db"), readOnly: false)
        try manifest.execute("CREATE TABLE Files (fileID, domain, relativePath, flags, file)")
        /// Lists the file and returns where it goes.
        func add(_ path: String) throws -> URL {
            let id = Insecure.SHA1.hash(data: Data("\(WhatsAppVariant.personal.domain)-\(path)".utf8))
                .map { String(format: "%02x", $0) }.joined()
            let file = folder.appending(path: "\(id.prefix(2))/\(id)")
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manifest.execute(
                "INSERT INTO Files VALUES (?, ?, ?, 1, NULL)",
                [.text(id), .text(WhatsAppVariant.personal.domain), .text(path)])
            return file
        }
        try fill(SQLiteDatabase(url: add("ChatStorage.sqlite"), readOnly: false))
        try photo().write(to: add("Message/Media/photo.png"))
        try Data("not a real recording".utf8).write(to: add("Message/Media/voice.opus"))
    }

    /// An invented photo: sky, sea and a lighthouse.
    private static func photo() -> Data {
        let data = NSMutableData()
        guard let context = CGContext(
            data: nil, width: 1_200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Data() }
        func paint(_ red: Double, _ green: Double, _ blue: Double, _ rects: CGRect...) {
            context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
            context.fill(rects)
        }
        paint(0.66, 0.80, 0.90, CGRect(x: 0, y: 0, width: 1_200, height: 800))
        paint(0.20, 0.42, 0.55, CGRect(x: 0, y: 0, width: 1_200, height: 240))
        paint(0.35, 0.45, 0.32, CGRect(x: 640, y: 160, width: 560, height: 130))
        paint(0.97, 0.97, 0.95, CGRect(x: 820, y: 290, width: 120, height: 330))
        paint(0.75, 0.22, 0.18, CGRect(x: 820, y: 360, width: 120, height: 60), CGRect(x: 820, y: 480, width: 120, height: 60),
              CGRect(x: 840, y: 690, width: 80, height: 30))
        paint(0.98, 0.85, 0.40, CGRect(x: 845, y: 620, width: 70, height: 70))
        if let image = context.makeImage(),
           let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return data as Data
    }

    private static func fill(_ database: SQLiteDatabase) throws {
        for table in [
            "ZWACHATSESSION (Z_PK, ZCONTACTJID, ZPARTNERNAME, ZGROUPINFO)",
            """
            ZWAMESSAGE (Z_PK, ZCHATSESSION, ZGROUPMEMBER, ZISFROMME, ZMESSAGEDATE, ZTEXT, ZMESSAGETYPE, ZSTANZAID,
                ZSTARRED, ZPUSHNAME, ZMESSAGEINFO)
            """,
            "ZWAGROUPMEMBER (Z_PK, ZMEMBERJID, ZCHATSESSION)", "ZWAMEDIAITEM (ZMESSAGE, ZTITLE, ZMEDIALOCALPATH, ZMETADATA, ZVCARDNAME, ZVCARDSTRING, ZLATITUDE, ZLONGITUDE)",
            "ZWAMESSAGEINFO (Z_PK, ZRECEIPTINFO)",
            "ZWAPROFILEPUSHNAME (ZJID, ZPUSHNAME)",
        ] { try database.execute("CREATE TABLE \(table)") }

        var id: Int64 = 0
        /// `minutes` counts back from 14 March 2025, 09:41 UTC.
        func message(
            _ chat: Int64, _ text: String?, minutes: Double, type: Int64 = 0, me: Bool = false, member: Int64? = nil,
            caption: String? = nil, file: String? = nil, answers: Int64? = nil, forwarded: Bool = false
        ) throws {
            id += 1
            try database.execute("INSERT INTO ZWAMESSAGE VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, NULL)", [
                .integer(id), .integer(chat), member.map { .integer($0) } ?? .null, .integer(me ? 1 : 0),
                .real(763_638_060 - minutes * 60), text.map { .text($0) } ?? .null, .integer(type), .text("DEMO\(id)"),
            ])
            // As in the spec: field 5 is the ID of the message answered, field 17 how often it was forwarded.
            let answered = answers.map { [UInt8]("DEMO\($0)".utf8) }.map { [0x2A, UInt8($0.count)] + $0 } ?? []
            let metadata = answered + (forwarded ? [0x88, 0x01, 0x01] : [])
            if caption != nil || file != nil || !metadata.isEmpty {
                try database.execute("INSERT INTO ZWAMEDIAITEM VALUES (?, ?, ?, unhex(?), NULL, NULL, NULL, NULL)", [
                    .integer(id), caption.map { .text($0) } ?? .null, file.map { .text($0) } ?? .null,
                    .text(metadata.map { String(format: "%02x", $0) }.joined()),
                ])
            }
        }
        func chat(_ id: Int64, _ jid: String, _ name: String?, isGroup: Bool = false) throws {
            try database.execute("INSERT INTO ZWACHATSESSION VALUES (?, ?, ?, ?)", [
                .integer(id), .text(jid), name.map { .text($0) } ?? .null, isGroup ? .integer(1) : .null,
            ])
        }

        /// Protobuf, for fields below 16 and content below 128 bytes.
        func field(_ number: UInt8, _ content: [UInt8]) -> [UInt8] { [number << 3 | 2, UInt8(content.count)] + content }
        func field(_ number: UInt8, _ text: String) -> [UInt8] { field(number, [UInt8](text.utf8)) }
        func receipt(_ message: Int64, _ bytes: [UInt8]) throws {
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            try database.execute("INSERT INTO ZWAMESSAGEINFO VALUES (?, unhex(?))", [.integer(message), .text(hex)])
            try database.execute("UPDATE ZWAMESSAGE SET ZMESSAGEINFO = Z_PK WHERE Z_PK = ?", [.integer(message)])
        }

        try database.transaction {
            try chat(1, pedro, "Pedro Almeida")
            let talk: [(String, Bool)] = [
                ("Good morning, any news about the train?", false), ("It leaves on Tuesday", true),
                ("Great. Do we need to book seats?", false), ("I will do it today", true),
                ("How far is the lighthouse from the station?", false), ("About 12 km along the coast", true),
                ("That is far, last time it was 9", false), ("Let me ask Maria", true),
            ]
            for (number, line) in (0..<240).map({ ($0, talk[$0 % talk.count]) }) {
                try message(1, line.0, minutes: 90_000 - Double(number) * 370, me: line.1)
            }
            try message(1, nil, minutes: 60, type: 1, caption: "View of the lighthouse", file: "Media/photo.png")
            try message(1, nil, minutes: 50, type: 3, file: "Media/voice.opus")
            try message(1, nil, minutes: 40, type: 14)
            try message(1, "Can we get 2 tickets to the lighthouse in April", minutes: 0)
            try message(1, "Yes, I will book tomorrow", minutes: -3, me: true, answers: id)
            try message(1, "The lighthouse opens at 10", minutes: -8, forwarded: true)
            try message(1, "Is it still there?", minutes: -9, me: true, answers: 9_999_999)

            try message(1, "I moved the booking to Friday", minutes: -20)
            try database.execute("UPDATE ZWAMESSAGE SET ZSTARRED = 1, ZPUSHNAME = 'OgEB' WHERE Z_PK = ?", [.integer(id)])
            // Field 7: a heart from Pedro and a thumbs up from the owner.
            try receipt(id, field(7, field(1, field(2, pedro) + field(3, "❤️")) + field(2, field(2, "👍"))))
            try message(1, nil, minutes: -21, type: 4, caption: "")
            try database.execute("UPDATE ZWAMEDIAITEM SET ZVCARDSTRING = ? WHERE ZMESSAGE = ?", [
                .text("BEGIN:VCARD\nFN:Maria Sousa\nTEL:+351 922 222 222\nEND:VCARD"), .integer(id),
            ])
            try message(1, "The lighthouse", minutes: -22, type: 5, caption: "")
            try database.execute(
                "UPDATE ZWAMEDIAITEM SET ZLATITUDE = 38.5, ZLONGITUDE = -9.25 WHERE ZMESSAGE = ?", [.integer(id)])

            try chat(2, "120363000000000001@g.us", "Book club", isGroup: true)
            let members = [(1, pedro), (2, "4512345678@s.whatsapp.net"), (3, "99@lid")]
            for (member, jid) in members {
                try database.execute("INSERT INTO ZWAGROUPMEMBER VALUES (?, ?, 2)", [.integer(Int64(member)), .text(jid)])
            }
            try message(2, "Book club", minutes: 500, type: 6)
            try message(2, "Rødkål efter lighthouse-turen 🚲", minutes: 300, member: 2)
            try message(2, "我们要去灯塔吗", minutes: 280, member: 3)
            try message(2, "Which book is next?", minutes: 270, type: 46, me: true)
            try receipt(id, field(8, field(2, "Which book is next?")
                + field(3, field(1, "The lighthouse")) + field(3, field(1, "The windmill"))
                + field(5, [0x08, 0x00] + field(4, pedro)) + field(6, [0x08, 0x00])))
            try message(2, nil, minutes: 265, type: 66, member: 2)
            try message(2, "Lighthouse again", minutes: 250, member: 1, answers: id - 3)
            try message(2, "pay", minutes: 240, type: 99, member: 3)
            try message(2, nil, minutes: 230, type: 15, member: 2)

            try chat(3, "971500000001@s.whatsapp.net", "أحمد منصور")
            try message(3, "صباح الخير، هل لديك 2 تذكرة إلى lighthouse لشهر أبريل؟", minutes: 700)
            try message(3, "نعم، سأخبرك غدا", minutes: 690, me: true)

            try chat(4, "4587654321@s.whatsapp.net", nil)
            let long = "This is one long message about trains, weather and packing. "
            try message(4, String(repeating: long, count: 5_000 / long.count + 1), minutes: 900)

            try chat(5, "120363000000000002@g.us", "Daily steps", isGroup: true)
            for number in 0..<50_000 {
                try message(
                    5, "Walked \(9_000 + number % 700) steps, day \(number)", minutes: 1_000 + Double(50_000 - number) * 9,
                    member: Int64(number % 3 + 1))
            }

            let names = [
                "Maria Sousa", "Jens Holm", "Running club", "Li Wei", "Camille Durand", "Tom Becker",
                "Neighbours", "Ana Ribeiro", "Piotr Nowak",
            ]
            for (number, name) in names.enumerated() {
                let chatID = Int64(10 + number)
                try chat(chatID, "45111111\(chatID)@s.whatsapp.net", name)
                try message(chatID, "Hello, this is \(name)", minutes: 2_000 + Double(number) * 3_100)
                try message(chatID, "Thanks, I will get back to you", minutes: 1_990 + Double(number) * 3_100, me: true)
            }
            try chat(30, "status@broadcast", nil)
            try message(30, "A status update", minutes: 100)
        }
    }
}
