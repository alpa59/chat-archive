import Foundation
import Testing
@testable import ArchiveCore

@Suite struct ImportServiceTests {
    private let pedro = "4512345678@s.whatsapp.net"
    private let maria = "351911111111@s.whatsapp.net"

    private struct Setup {
        let store: ArchiveStore
        let archive: URL
        let service: ImportService
        let backups: URL
        let work: URL

        var workFolderIsEmpty: Bool {
            ((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []).isEmpty
        }

        func count(_ text: String) async throws -> Int {
            try await store.search(#require(SearchQuery(text)), filter: SearchFilter()).map(\.count).reduce(0, +)
        }
    }

    private func withService(_ body: (Setup) async throws -> Void) async throws {
        try await Fixtures.withStore { store, folder in
            let root = FileManager.default.temporaryDirectory.appending(path: "ImportServiceTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let work = root.appending(path: "Work")
            try await body(Setup(
                store: store, archive: folder, service: ImportService(store: store, workFolder: work),
                backups: root.appending(path: "Backup"), work: work))
        }
    }

    private func conversation(_ database: ChatDatabase) throws {
        try database.chat(1, pedro, name: "Pedro Almeida")
        try database.chat(2, maria, name: "Maria")
        try database.message(1, chat: 1, "Can we get 2 tickets to the lighthouse in April", date: 10)
        try database.message(2, chat: 1, "Yes, I will book tomorrow", date: 20, fromMe: true)
        try database.message(3, chat: 2, "zanzibar", date: 30)
        try database.message(4, chat: 1, type: 66, date: 40)
    }

    private let ignore: @Sendable (Int, Int) -> Void = { _, _ in }

    @Test func endToEnd() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            let prepared = try await setup.service.prepare(backup)
            #expect(prepared.sources.map(\.variant) == [.personal])
            #expect(prepared.sources.first?.chats.map(\.name) == ["Maria", "Pedro Almeida"])
            #expect(prepared.sources.first?.alreadyImported == [])

            let result = try await setup.service.run(prepared, chosen: [.personal: [pedro, maria]], progress: ignore)
            #expect(result.counts == ImportCounts(added: 3))
            #expect(result.summary.read == 4)
            #expect(result.summary.pollVotes == 1)
            #expect(try await setup.count("lighthouse") == 1)
        }
    }

    @Test func encryptedEndToEnd() async throws {
        try await withService { setup in
            _ = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            try Fixtures.encrypt(setup.backups.appending(path: "PHONE-1"))
            let backup = try #require(try BackupLocator.backups(in: setup.backups).first)
            #expect(backup.isEncrypted)
            await #expect(throws: ImportError.wrongPassword) {
                try await setup.service.prepare(backup, password: "another")
            }
            #expect(setup.workFolderIsEmpty)
            let prepared = try await setup.service.prepare(backup, password: Fixtures.backupPassword)
            _ = try await setup.service.run(prepared, chosen: [.personal: [pedro]], progress: ignore)
            #expect(try await setup.count("lighthouse") == 1)
            #expect(setup.workFolderIsEmpty)
        }
    }

    /// WhatsApp's databases are in WAL mode, and a backup can hold them without their -wal and -shm files.
    @Test func walDatabasesWithoutTheirSideFilesAreRead() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: {
                try conversation($0)
                try $0.database.execute("PRAGMA journal_mode = WAL")
            }])
            try Fixtures.withTemporaryFolder { folder in
                let url = folder.appending(path: "ContactsV2.sqlite")
                do {
                    let contacts = try ContactsDatabase(at: url)
                    try contacts.contact(pedro, "Pedro from contacts")
                    try contacts.database.execute("PRAGMA journal_mode = WAL")
                }
                try Fixtures.addFile(
                    Data(contentsOf: url), domain: WhatsAppVariant.personal.domain, path: "ContactsV2.sqlite",
                    to: backup.folder)
            }
            try SQLiteDatabase(url: backup.folder.appending(path: "Manifest.db"), readOnly: false)
                .execute("PRAGMA journal_mode = WAL")
            let prepared = try await setup.service.prepare(backup)
            #expect(prepared.sources.first?.chats.map(\.name) == ["Maria", "Pedro from contacts"])
        }
    }

    @Test func bothVariantsAreImported() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(
                in: setup.backups, [.personal: conversation, .business: conversation])
            let prepared = try await setup.service.prepare(backup)
            let result = try await setup.service.run(
                prepared, chosen: [.personal: [pedro], .business: [pedro]], progress: ignore)
            #expect(result.counts == ImportCounts(added: 4))
            #expect(result.summary.read == 6)
            #expect(try await setup.store.phones().map(\.variant) == [.personal, .business])
        }
    }

    @Test func onlyChosenChatsAreImported() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            let prepared = try await setup.service.prepare(backup)
            _ = try await setup.service.run(prepared, chosen: [.personal: [pedro]], progress: ignore)

            let files = try FileManager.default.contentsOfDirectory(at: setup.archive, includingPropertiesForKeys: nil)
                .map { try Data(contentsOf: $0) }
            #expect(files.contains { $0.range(of: Data("lighthouse".utf8)) != nil })
            #expect(!files.contains { $0.range(of: Data("zanzibar".utf8)) != nil })
            #expect(!files.contains { $0.range(of: Data(maria.utf8)) != nil })
        }
    }

    @Test func earlierChoicesAreRemembered() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            let first = try await setup.service.prepare(backup)
            _ = try await setup.service.run(first, chosen: [.personal: [pedro]], progress: ignore)
            let second = try await setup.service.prepare(backup)
            #expect(second.sources.first?.alreadyImported == [pedro])
        }
    }

    @Test func workFolderIsEmptyAfterSuccess() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            let prepared = try await setup.service.prepare(backup)
            #expect(!setup.workFolderIsEmpty)
            _ = try await setup.service.run(prepared, chosen: [.personal: [pedro]], progress: ignore)
            #expect(setup.workFolderIsEmpty)
        }
    }

    @Test func workFolderIsEmptyAfterFailure() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: {
                try $0.database.execute("DROP TABLE ZWAMEDIAITEM")
            }])
            await #expect(throws: ImportError.unfamiliarDatabase(
                missing: ["ZWAMEDIAITEM.ZMEDIALOCALPATH", "ZWAMEDIAITEM.ZMESSAGE", "ZWAMEDIAITEM.ZTITLE"])) {
                try await setup.service.prepare(backup)
            }
            #expect(setup.workFolderIsEmpty)
        }
    }

    @Test func sweepRemovesLeftovers() throws {
        try Fixtures.withTemporaryFolder { folder in
            let work = folder.appending(path: "Work")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try Data("left".utf8).write(to: work.appending(path: "ChatStorage.sqlite"))
            ImportService.sweep(work)
            #expect(!FileManager.default.fileExists(atPath: work.path))
        }
    }

    @Test func cancelStopsAndChangesNothing() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation, .business: {
                database in
                try database.chat(1, pedro)
                try database.database.transaction {
                    for id in 1...2_500 { try database.message(Int64(id), chat: 1, "m\(id)", date: Double(id)) }
                }
            }])
            let prepared = try await setup.service.prepare(backup)
            let work = Task {
                // Cancels once the first variant is in and the second is half done.
                try await setup.service.run(prepared, chosen: [.personal: [pedro], .business: [pedro]]) { done, _ in
                    if done >= 1_000 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            await #expect(throws: CancellationError.self) { try await work.value }
            #expect(try await setup.store.phones() == [])
            #expect(try await setup.count("lighthouse") == 0)
            #expect(setup.workFolderIsEmpty)
        }
    }

    @Test func variantWithoutChatsIsPassedOn() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, [.personal: conversation])
            try Fixtures.addFile(
                Data(), domain: WhatsAppVariant.business.domain, path: "other.plist", to: backup.folder)
            #expect(try await setup.service.prepare(backup).withoutChats == [.business])
        }
    }

    @Test func reportHoldsNoPrivateData() async throws {
        try await withService { setup in
            let backup = try Fixtures.makeWhatsAppBackup(in: setup.backups, name: "Sam's iPhone", [.personal: {
                try conversation($0)
                try $0.message(9, chat: 1, "secret", type: 99)
            }])
            let prepared = try await setup.service.prepare(backup)
            let result = try await setup.service.run(prepared, chosen: [.personal: [pedro, maria]], progress: ignore)
            for error: ImportError in [
                .backupUnfinished, .backupEncrypted, .wrongPassword, .chatsMissing, .whatsAppNotFound,
                .unfamiliarDatabase(missing: ["ZWAMESSAGE.ZSTANZAID"]), .notEnoughSpace(neededBytes: 5),
                .unreadable(code: 26),
            ] {
                let text = DiagnosticReport(
                    error: error, iosVersion: backup.iosVersion, summary: result.summary).text
                for secret in ["Sam", "Pedro", "Maria", "4512345678", "lighthouse", "secret", "PHONE-1", "/"] {
                    #expect(!text.contains(secret))
                }
                #expect(text.contains("19.2"))
                #expect(text.contains("type 99: 1"))
            }
            let layout = DiagnosticReport(
                error: .unfamiliarDatabase(missing: ["ZWAMESSAGE.ZSTANZAID"]), iosVersion: nil, summary: nil).text
            #expect(layout.contains("ZWAMESSAGE.ZSTANZAID"))
        }
    }
}
