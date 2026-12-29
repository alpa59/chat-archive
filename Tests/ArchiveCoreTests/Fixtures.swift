import CommonCrypto
import CryptoKit
import Foundation
@testable import ArchiveCore

/// Invented backups in a temporary folder. Nothing here comes from a real phone.
enum Fixtures {
    static func withTemporaryFolder<T>(_ body: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "ArchiveCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder)
    }

    static func withStore<T>(_ body: (ArchiveStore, URL) async throws -> T) async throws -> T {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "ArchiveCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await body(ArchiveStore(folder: folder), folder)
    }

    static func backupInfo(deviceID: String = "PHONE-1", name: String = "Test iPhone") -> BackupInfo {
        BackupInfo(
            folder: URL(filePath: "/nowhere"), deviceID: deviceID, deviceName: name, iosVersion: "19.2",
            finishedAt: .now, isEncrypted: false)
    }

    /// `date` is in seconds since 2001.
    static func message(
        _ key: String, _ text: String?, chat: String = "a", date: Double = 0, fromMe: Bool = false,
        kind: MessageKind = .text, replyTo: String? = nil, isForwarded: Bool = false
    ) -> SourceMessage {
        SourceMessage(
            key: key, chatJID: chat, sentAt: Date(timeIntervalSinceReferenceDate: date), isFromMe: fromMe,
            senderName: fromMe ? nil : "Pedro", kind: kind, text: text, replyTo: replyTo, isForwarded: isForwarded)
    }

    /// Imports the messages, with one chat per chat JID they use, named "Chat <JID>".
    @discardableResult
    static func importMessages(
        _ messages: [SourceMessage], into store: ArchiveStore, from backup: BackupInfo = backupInfo(),
        failing: Bool = false
    ) async throws -> ImportCounts {
        let chats = Set(messages.map(\.chatJID)).sorted().map {
            SourceChat(jid: $0, name: "Chat \($0)", isGroup: false, messageCount: 0, lastMessageAt: nil)
        }
        return try await store.importMessages(
            from: backup, sources: [ImportSource(variant: .personal, chats: chats)]
        ) { _, deliver in
            for message in messages { try deliver(message) }
            if failing { throw ImportError.unreadable(code: 1) }
            return ReadSummary()
        }.0
    }

    /// A finished backup in `root` with one WhatsApp database per variant.
    static func makeWhatsAppBackup(
        in root: URL, deviceID: String = "PHONE-1", name: String = "Test iPhone",
        _ fill: [WhatsAppVariant: (ChatDatabase) throws -> Void]
    ) throws -> BackupInfo {
        let folder = try makeBackup(in: root, deviceID: deviceID, name: name)
        for (variant, fill) in fill {
            try withTemporaryFolder { temporary in
                let url = temporary.appending(path: "ChatStorage.sqlite")
                try fill(ChatDatabase(at: url))
                try addFile(Data(contentsOf: url), domain: variant.domain, path: "ChatStorage.sqlite", to: folder)
            }
        }
        return try BackupLocator.backups(in: root).first { $0.deviceID == deviceID }!
    }

    /// `finished: nil` makes a backup that is still running.
    @discardableResult
    static func makeBackup(
        in root: URL,
        deviceID: String = "00008110-000A1B2C3D4E5F60",
        name: String = "Test iPhone",
        finished: Date? = .now,
        encrypted: Bool = false
    ) throws -> URL {
        let folder = root.appending(path: deviceID, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writePlist([
            "Device Name": name,
            "Product Version": "19.2",
            "Unique Identifier": deviceID,
        ], to: folder.appending(path: "Info.plist"))
        try writePlist([
            "SnapshotState": finished == nil ? "uploading" : "finished",
            "Date": finished ?? Date.now,
        ], to: folder.appending(path: "Status.plist"))
        try writePlist(["IsEncrypted": encrypted], to: folder.appending(path: "Manifest.plist"))
        return folder
    }

    static func fileID(domain: String, path: String) -> String {
        Insecure.SHA1.hash(data: Data("\(domain)-\(path)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func addFile(_ data: Data, domain: String, path: String, to backup: URL) throws {
        let id = fileID(domain: domain, path: path)
        let folder = backup.appending(path: String(id.prefix(2)), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: id))

        let manifest = try SQLiteDatabase(url: backup.appending(path: "Manifest.db"), readOnly: false)
        try manifest.execute("""
            CREATE TABLE IF NOT EXISTS Files (
                fileID TEXT PRIMARY KEY, domain TEXT, relativePath TEXT, flags INTEGER, file BLOB)
            """)
        try manifest.execute(
            "INSERT INTO Files (fileID, domain, relativePath, flags) VALUES (?, ?, ?, 1)",
            [.text(id), .text(domain), .text(path)])
    }

    static let backupPassword = "invented password"
    /// The key for that password with the salts and rounds below, from Python's hashlib and not from the app's code.
    private static let passwordKey = "c218c8e63b7f3dcd8f1485533f658b8e6a6ae90c707ddab7362dafb38e783396"

    /// Turns a finished backup into an encrypted one, laid out as the spec describes.
    static func encrypt(_ backup: URL) throws {
        let wrappingKey = SymmetricKey(data: Data(stride(from: 0, to: 64, by: 2).map {
            UInt8(passwordKey.dropFirst($0).prefix(2), radix: 16)!
        }))
        let classKeys: [UInt32: SymmetricKey] = [3: .init(size: .bits256), 4: .init(size: .bits256)]
        func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        func wrapped(_ key: SymmetricKey, _ classID: UInt32) throws -> Data {
            withUnsafeBytes(of: classID.littleEndian) { Data($0) }
                + (try AES.KeyWrap.wrap(key, using: classKeys[classID]!))
        }

        var tags: [(String, Data)] = [
            ("VERS", number(5)), ("TYPE", number(1)), ("UUID", Data(count: 16)), ("WRAP", number(0)),
            ("SALT", Data(repeating: 2, count: 20)), ("ITER", number(100)),
            ("DPIC", number(1_000)), ("DPSL", Data(repeating: 1, count: 20)),
        ]
        for (id, key) in classKeys {
            tags += [("UUID", Data(count: 16)), ("CLAS", number(id)), ("WRAP", number(2)), ("KTYP", number(0)),
                     ("WPKY", try AES.KeyWrap.wrap(key, using: wrappingKey))]
        }
        let keyBag = tags.reduce(Data()) { $0 + Data($1.0.utf8) + number(UInt32($1.1.count)) + $1.1 }

        let manifestURL = backup.appending(path: "Manifest.db")
        do {
            let manifest = try SQLiteDatabase(url: manifestURL, readOnly: false)
            var ids: [String] = []
            try manifest.query("SELECT fileID FROM Files") { ids.append($0.text(0)!) }
            for id in ids {
                let key = SymmetricKey(size: .bits256)
                let url = backup.appending(path: "\(id.prefix(2))/\(id)")
                try aes(Data(contentsOf: url), key, padded: true).write(to: url)
                let archiver = NSKeyedArchiver(requiringSecureCoding: false)
                archiver.setClassName("MBFile", for: FakeFileRecord.self)
                archiver.encode(FakeFileRecord(key: try wrapped(key, 3)), forKey: NSKeyedArchiveRootObjectKey)
                let hex = archiver.encodedData.map { String(format: "%02x", $0) }.joined()
                try manifest.execute("UPDATE Files SET file = unhex(?) WHERE fileID = ?", [.text(hex), .text(id)])
            }
        }
        let manifestKey = SymmetricKey(size: .bits256)
        try aes(Data(contentsOf: manifestURL), manifestKey, padded: false).write(to: manifestURL)
        try writePlist(
            ["IsEncrypted": true, "BackupKeyBag": keyBag, "ManifestKey": wrapped(manifestKey, 4)],
            to: backup.appending(path: "Manifest.plist"))
    }

    private static func aes(_ data: Data, _ key: SymmetricKey, padded: Bool) -> Data {
        var output = Data(count: data.count + 16)
        var count = 0
        let status = output.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { data in
                key.withUnsafeBytes { key in
                    CCCrypt(
                        CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(padded ? kCCOptionPKCS7Padding : 0), key.baseAddress, key.count, nil,
                        data.baseAddress, data.count, output.baseAddress, output.count, &count)
                }
            }
        }
        precondition(status == kCCSuccess)
        return output.prefix(count)
    }

    private static func writePlist(_ values: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: url)
    }
}

/// What Apple stores about each file in an encrypted backup.
final class FakeFileRecord: NSObject, NSCoding {
    private let key: Data

    init(key: Data) { self.key = key }
    init?(coder: NSCoder) { nil }

    func encode(with coder: NSCoder) {
        coder.encode(3, forKey: "ProtectionClass")
        coder.encode(NSMutableData(data: key), forKey: "EncryptionKey")
    }
}
