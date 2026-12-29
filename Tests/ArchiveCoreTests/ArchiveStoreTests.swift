import Foundation
import Testing
@testable import ArchiveCore

@Suite struct ArchiveStoreTests {
    private func texts(_ store: ArchiveStore, chat jid: String = "a") async throws -> [String?] {
        guard let chat = try await store.chats(phone: nil).first(where: { $0.jid == jid }) else { return [] }
        return try await store.messages(chat: chat.id, around: nil, limit: 1_000).map(\.text)
    }

    /// Looks a word up in the index itself. Search has its own tests.
    private func indexed(_ word: String, in folder: URL) throws -> Int64? {
        var count: Int64?
        try SQLiteDatabase(url: folder.appending(path: "Archive.sqlite"), readOnly: true)
            .query("SELECT count(*) FROM message_text WHERE message_text MATCH ?", [.text(word)]) {
                count = $0.int(0)
            }
        return count
    }

    @Test func importThenBrowse() async throws {
        try await Fixtures.withStore { store, _ in
            let counts = try await Fixtures.importMessages([
                Fixtures.message("2", "second", date: 20, fromMe: true),
                Fixtures.message("1", "first", date: 10),
                Fixtures.message("3", "other", chat: "b", date: 30),
            ], into: store)
            #expect(counts == ImportCounts(added: 3))

            let phones = try await store.phones()
            #expect(phones.map(\.name) == ["Test iPhone"])
            let chats = try await store.chats(phone: phones.first?.id)
            #expect(chats.map(\.name) == ["Chat b", "Chat a"])
            #expect(chats.map(\.messageCount) == [1, 2])
            #expect(chats.last?.lastMessageAt == Date(timeIntervalSinceReferenceDate: 20))

            let messages = try await store.messages(chat: #require(chats.last).id, around: nil, limit: 10)
            #expect(messages.map(\.text) == ["first", "second"])
            #expect(messages.map(\.senderName) == ["Pedro", nil])
            #expect(messages.map(\.isFromMe) == [false, true])
            #expect(try await store.importedChats(deviceID: "PHONE-1", variant: .personal) == ["a", "b"])
            #expect(try await store.importedChats(deviceID: "PHONE-1", variant: .business) == [])
        }
    }

    @Test(arguments: [
        ("4512345678@s.whatsapp.net", "+4512345678"), ("120363000000000001@g.us", nil), ("99@lid", nil),
        ("@s.whatsapp.net", nil), ("0@broadcast", nil),
    ])
    func chatHasItsNumber(jid: String, number: String?) {
        let chat = ArchivedChat(
            id: 1, phoneID: 1, jid: jid, name: "Pedro", isGroup: false, messageCount: 0, lastMessageAt: nil)
        #expect(chat.phoneNumber == number)
    }

    @Test func archiveSurvivesReopening() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "kept")], into: store)
            #expect(try await texts(ArchiveStore(folder: folder)) == ["kept"])
        }
    }

    @Test func secondImportAddsOnlyNew() async throws {
        try await Fixtures.withStore { store, _ in
            let three = (1...3).map { Fixtures.message("\($0)", "m\($0)", date: Double($0)) }
            try await Fixtures.importMessages(three, into: store)
            let counts = try await Fixtures.importMessages(
                three + [Fixtures.message("4", "m4", date: 4)], into: store)
            #expect(counts == ImportCounts(added: 1, updated: 0, unchanged: 3))
            #expect(try await texts(store) == ["m1", "m2", "m3", "m4"])
            #expect(try await store.phones().count == 1)
        }
    }

    @Test func editedMessageIsUpdated() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "lighthouse")], into: store)
            let counts = try await Fixtures.importMessages([Fixtures.message("1", "windmill")], into: store)
            #expect(counts == ImportCounts(updated: 1))
            #expect(try await texts(store) == ["windmill"])
            #expect(try indexed("lighthouse", in: folder) == 0)
            #expect(try indexed("windmill", in: folder) == 1)
        }
    }

    @Test func deletedMessageLosesItsText() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "lighthouse")], into: store)
            try await Fixtures.importMessages([Fixtures.message("1", nil, kind: .deleted)], into: store)
            #expect(try await texts(store) == [nil])
            #expect(try indexed("lighthouse", in: folder) == 0)
        }
    }

    @Test func goneFromPhoneStays() async throws {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages(
                [Fixtures.message("1", "one", date: 1), Fixtures.message("2", "two", date: 2)], into: store)
            try await Fixtures.importMessages([Fixtures.message("2", "two", date: 2)], into: store)
            #expect(try await texts(store) == ["one", "two"])
        }
    }

    @Test func failureLeavesArchiveUntouched() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "before")], into: store)
            await #expect(throws: ImportError.unreadable(code: 1)) {
                try await Fixtures.importMessages(
                    [Fixtures.message("1", "changed"), Fixtures.message("9", "new", chat: "b")],
                    into: store, failing: true)
            }
            #expect(try await texts(store) == ["before"])
            #expect(try await store.chats(phone: nil).map(\.jid) == ["a"])
            #expect(try indexed("changed", in: folder) == 0)
        }
    }

    @Test func samePersonOnTwoPhones() async throws {
        try await Fixtures.withStore { store, _ in
            for phone in ["PHONE-1", "PHONE-2"] {
                try await Fixtures.importMessages(
                    [Fixtures.message("1", phone)], into: store, from: Fixtures.backupInfo(deviceID: phone))
            }
            #expect(try await store.phones().count == 2)
            #expect(try await store.chats(phone: nil).map(\.jid) == ["a", "a"])
        }
    }

    @Test func deletePhoneRemovesEverything() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "zanzibar")], into: store)
            try await Fixtures.importMessages(
                [Fixtures.message("1", "kept", chat: "b")], into: store,
                from: Fixtures.backupInfo(deviceID: "PHONE-2"))
            #expect(try filesContain("zanzibar", in: folder))

            let phone = try #require(try await store.phones().first { $0.deviceID == "PHONE-1" })
            try await store.deletePhone(phone.id)

            #expect(try await store.phones().map(\.deviceID) == ["PHONE-2"])
            #expect(try await store.chats(phone: nil).map(\.jid) == ["b"])
            #expect(try await texts(store, chat: "b") == ["kept"])
            #expect(try indexed("kept", in: folder) == 1)
            #expect(try indexed("zanzibar", in: folder) == 0)
            #expect(try !filesContain("zanzibar", in: folder))
        }
    }

    private func filesContain(_ word: String, in folder: URL) throws -> Bool {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .contains { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }
    }

    @Test func aroundCentresOnAMessage() async throws {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages(
                (1...100).map { Fixtures.message("\($0)", "\($0)", date: Double($0)) }, into: store)
            let chat = try #require(try await store.chats(phone: nil).first).id
            let all = try await store.messages(chat: chat, around: nil, limit: 100)
            let page = try await store.messages(chat: chat, around: all[49].id, limit: 20)
            #expect(page.compactMap(\.text) == (40...59).map(String.init))
            #expect(try await store.messages(chat: chat, around: nil, limit: 2).map(\.text) == ["99", "100"])
        }
    }

    @Test func sameSecondKeepsOrder() async throws {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages(
                ["a", "b", "c", "d"].map { Fixtures.message($0, $0, date: 5) }, into: store)
            let chat = try #require(try await store.chats(phone: nil).first).id
            let last = try await store.messages(chat: chat, around: nil, limit: 2)
            let earlier = try await store.messages(chat: chat, before: last[0].id, limit: 2)
            #expect((earlier + last).map(\.text) == ["a", "b", "c", "d"])
            #expect(try await store.messages(chat: chat, after: earlier[0].id, limit: 2).map(\.text) == ["b", "c"])
        }
    }

    @Test func excludedFromTimeMachine() async throws {
        try await Fixtures.withStore { _, folder in
            let values = try URL(filePath: folder.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(values.isExcludedFromBackup == true)
        }
    }

    @Test func firstVersionIsUpgraded() async throws {
        try await Fixtures.withStore { store, folder in
            try await Fixtures.importMessages([Fixtures.message("1", "kept")], into: store)
            // As the first version left it.
            let database = try SQLiteDatabase(url: folder.appending(path: "Archive.sqlite"), readOnly: false)
            try database.execute("ALTER TABLE messages DROP COLUMN media")
            try database.execute("PRAGMA user_version = 1")
            #expect(try await texts(ArchiveStore(folder: folder)) == ["kept"])
        }
    }

    @Test func newerArchiveIsRefused() async throws {
        try await Fixtures.withStore { _, folder in
            try SQLiteDatabase(url: folder.appending(path: "Archive.sqlite"), readOnly: false)
                .execute("PRAGMA user_version = 3")
            #expect(throws: ArchiveError.newerVersion) { try ArchiveStore(folder: folder) }
        }
    }
}
