import Foundation
import Testing
@testable import ArchiveCore

@Suite struct BackupExtractorTests {
    private let personal = WhatsAppVariant.personal.domain
    private let business = WhatsAppVariant.business.domain

    /// Makes a backup, lets `fill` add files, and runs the extractor on it.
    private func extract(
        finished: Date? = .now,
        encrypted: Bool = false,
        password: String? = nil,
        freeSpace: Int64 = .max,
        fill: (URL) throws -> Void = { _ in },
        check: (Extraction) throws -> Void = { _ in }
    ) throws {
        try Fixtures.withTemporaryFolder { root in
            let backups = root.appending(path: "Backup")
            let folder = try Fixtures.makeBackup(in: backups, finished: finished)
            try fill(folder)
            if encrypted { try Fixtures.encrypt(folder) }
            let info = try #require(try BackupLocator.backups(in: backups).first)
            let before = try contents(of: folder)
            defer { #expect((try? contents(of: folder)) == before) }
            try check(BackupExtractor.extract(
                from: info, to: root.appending(path: "Work"), password: password, freeSpace: { _ in freeSpace }))
        }
    }

    private func contents(of folder: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            files[path] = FileManager.default.contents(atPath: folder.appending(path: path).path) ?? Data()
        }
        return files
    }

    @Test func fixtureUsesApplesFileID() {
        #expect(Fixtures.fileID(domain: personal, path: "ChatStorage.sqlite")
            == "7c7fba66680ef796b916b067077cc246adacf01d")
        #expect(Fixtures.fileID(domain: business, path: "ChatStorage.sqlite")
            == "724bd3b98b18518b455a87c1f3ac3a0d189c4466")
    }

    @Test func copiesChatsAndContacts() throws {
        try extract(fill: {
            try Fixtures.addFile(Data("chats".utf8), domain: personal, path: "ChatStorage.sqlite", to: $0)
            try Fixtures.addFile(Data("contacts".utf8), domain: personal, path: "ContactsV2.sqlite", to: $0)
        }, check: {
            let files = try #require($0.databases.first)
            #expect(files.variant == .personal)
            #expect(try Data(contentsOf: files.chats) == Data("chats".utf8))
            let contacts = try #require(files.contacts)
            #expect(try Data(contentsOf: contacts) == Data("contacts".utf8))
        })
    }

    @Test func contactsAreOptional() throws {
        try extract(fill: {
            try Fixtures.addFile(Data("chats".utf8), domain: personal, path: "ChatStorage.sqlite", to: $0)
        }, check: {
            #expect($0.databases.count == 1)
            #expect($0.databases.first?.contacts == nil)
        })
    }

    @Test func bothVariantsAreReturned() throws {
        try extract(fill: {
            try Fixtures.addFile(Data("b".utf8), domain: business, path: "ChatStorage.sqlite", to: $0)
            try Fixtures.addFile(Data("p".utf8), domain: personal, path: "ChatStorage.sqlite", to: $0)
        }, check: {
            #expect($0.databases.map(\.variant) == [.personal, .business])
            let copied = try $0.databases.map { try Data(contentsOf: $0.chats) }
            #expect(copied == [Data("p".utf8), Data("b".utf8)])
            #expect($0.withoutChats == [])
        })
    }

    @Test func oneVariantWithoutChatsIsReported() throws {
        try extract(fill: {
            try Fixtures.addFile(Data("p".utf8), domain: personal, path: "ChatStorage.sqlite", to: $0)
            try Fixtures.addFile(Data("x".utf8), domain: business, path: "other.plist", to: $0)
        }, check: {
            #expect($0.databases.map(\.variant) == [.personal])
            #expect($0.withoutChats == [.business])
        })
    }

    @Test func walFileComesAlong() throws {
        try extract(fill: { backup in
            try Fixtures.withTemporaryFolder { folder in
                let url = folder.appending(path: "ChatStorage.sqlite")
                let source = try SQLiteDatabase(url: url, readOnly: false)
                try source.execute("PRAGMA journal_mode = WAL")
                try source.execute("PRAGMA wal_autocheckpoint = 0")
                try source.execute("CREATE TABLE t (word TEXT)")
                try source.execute("PRAGMA wal_checkpoint(TRUNCATE)")
                try source.execute("INSERT INTO t VALUES ('newest')")
                for name in ["ChatStorage.sqlite", "ChatStorage.sqlite-wal"] {
                    try Fixtures.addFile(
                        Data(contentsOf: folder.appending(path: name)), domain: personal, path: name, to: backup)
                }
            }
        }, check: {
            var words: [String?] = []
            try SQLiteDatabase(url: #require($0.databases.first).chats, readOnly: true)
                .query("SELECT word FROM t") { words.append($0.text(0)) }
            #expect(words == ["newest"])
        })
    }

    /// Longer than one read, and not a whole number of blocks.
    private let long = Data((0..<3_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    private func addLongChats(to backup: URL) throws {
        try Fixtures.addFile(long, domain: personal, path: "ChatStorage.sqlite", to: backup)
        try Fixtures.addFile(Data(count: 16), domain: personal, path: "ContactsV2.sqlite", to: backup)
    }

    @Test func encryptedBackupIsReadWithItsPassword() throws {
        try extract(encrypted: true, password: Fixtures.backupPassword, fill: addLongChats) {
            let files = try #require($0.databases.first)
            #expect(try Data(contentsOf: files.chats) == long)
            let contacts = try #require(files.contacts)
            #expect(try Data(contentsOf: contacts) == Data(count: 16))
        }
    }

    @Test func wrongPasswordIsNamed() {
        #expect(throws: ImportError.wrongPassword) {
            try extract(encrypted: true, password: "another", fill: addLongChats)
        }
    }

    @Test func encryptedBackupNeedsAPassword() {
        #expect(throws: ImportError.backupEncrypted) { try extract(encrypted: true, fill: addLongChats) }
    }

    @Test func damagedKeysAreUnreadable() throws {
        try Fixtures.withTemporaryFolder { root in
            try Fixtures.makeBackup(in: root, encrypted: true) // Says it is encrypted, but has no keys.
            let info = try #require(try BackupLocator.backups(in: root).first)
            #expect(throws: ImportError.unreadable(code: 11)) {
                try BackupExtractor.extract(from: info, to: root.appending(path: "Work"), password: "any")
            }
        }
    }

    @Test func unfinishedBackupIsRefused() throws {
        #expect(throws: ImportError.backupUnfinished) { try extract(finished: nil) }
    }

    @Test func whatsAppWithoutChats() throws {
        #expect(throws: ImportError.chatsMissing) {
            try extract(fill: { try Fixtures.addFile(Data(), domain: personal, path: "other.plist", to: $0) })
        }
    }

    @Test func noWhatsApp() throws {
        #expect(throws: ImportError.whatsAppNotFound) {
            try extract(fill: { try Fixtures.addFile(Data(), domain: "HomeDomain", path: "other.plist", to: $0) })
        }
    }

    @Test func tooLittleSpace() throws {
        let error = #expect(throws: ImportError.self) {
            try extract(freeSpace: 10, fill: {
                try Fixtures.addFile(Data("chats".utf8), domain: personal, path: "ChatStorage.sqlite", to: $0)
            })
        }
        guard case .notEnoughSpace(let needed) = error else {
            Issue.record("expected notEnoughSpace")
            return
        }
        #expect(needed > 10)
    }
}
