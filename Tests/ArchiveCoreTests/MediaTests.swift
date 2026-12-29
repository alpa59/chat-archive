import Foundation
import Testing
@testable import ArchiveCore

/// Photos and other files, shown from an invented backup.
@Suite struct MediaTests {
    private let pedro = "4512345678@s.whatsapp.net"
    private let photo = Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    private struct Setup {
        let store: ArchiveStore
        let archive: URL
        let backups: URL

        func messages(_ jid: String) async throws -> [ArchivedMessage] {
            guard let chat = try await store.chats(phone: nil).first(where: { $0.jid == jid }) else { return [] }
            return try await store.messages(chat: chat.id, around: nil, limit: 100)
        }

        /// Replaces the phone's backup, as Finder does, and imports every chat in `chosen`.
        func run(
            files: [String: Data], chosen: Set<String>, encrypted: Bool = false,
            _ fill: @escaping (ChatDatabase) throws -> Void
        ) async throws -> ImportCounts {
            try? FileManager.default.removeItem(at: backups)
            var backup = try Fixtures.makeWhatsAppBackup(in: backups, [.personal: fill])
            for (path, data) in files {
                try Fixtures.addFile(data, domain: WhatsAppVariant.personal.domain, path: path, to: backup.folder)
            }
            if encrypted {
                try Fixtures.encrypt(backup.folder)
                backup = try #require(try BackupLocator.backups(in: backups).first)
            }
            let service = ImportService(store: store, workFolder: backups.appending(path: "../Work").standardized)
            let prepared = try await service.prepare(backup, password: Fixtures.backupPassword)
            return try await service.run(prepared, chosen: [.personal: chosen]) { _, _ in }.counts
        }
    }

    private func withSetup(_ body: (Setup) async throws -> Void) async throws {
        try await Fixtures.withStore { store, folder in
            let root = FileManager.default.temporaryDirectory.appending(path: "MediaTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try await body(Setup(store: store, archive: folder, backups: root.appending(path: "Backup")))
        }
    }

    private func onePhoto(_ database: ChatDatabase) throws {
        try database.chat(1, pedro)
        try database.message(1, chat: 1, type: 1, title: "Label", file: "Media/p/a.JPG")
    }

    @Test(arguments: [false, true])
    func photosAreShownFromTheBackup(encrypted: Bool) async throws {
        try await withSetup { setup in
            let counts = try await setup.run(
                files: ["Message/Media/p/a.JPG": photo], chosen: [pedro], encrypted: encrypted
            ) {
                try onePhoto($0)
                try $0.message(2, chat: 1, type: 3, date: 2, file: "Media/p/gone.opus")
            }
            #expect(counts == ImportCounts(added: 2, filesMissing: 1))

            let messages = try await setup.messages(pedro)
            let media = try #require(messages.first?.media)
            #expect(media.ending == "jpg")
            #expect(try media.data(in: setup.backups) == photo)
            #expect(messages.first?.text == "Label")
            #expect(messages.last?.media == nil)
        }
    }

    @Test func nothingIsCopiedToTheArchive() async throws {
        try await withSetup { setup in
            _ = try await setup.run(files: ["Message/Media/p/a.JPG": photo], chosen: [pedro], onePhoto)
            for name in try FileManager.default.contentsOfDirectory(atPath: setup.archive.path) {
                #expect(name.hasPrefix("Archive.sqlite"))
                let data = try Data(contentsOf: setup.archive.appending(path: name))
                #expect(data.range(of: photo.prefix(200)) == nil)
            }
        }
    }

    @Test func earlierImportGetsItsPhotos() async throws {
        try await withSetup { setup in
            _ = try await setup.run(files: [:], chosen: [pedro], onePhoto)
            let files = ["Message/Media/p/a.JPG": photo]
            #expect(try await setup.run(files: files, chosen: [pedro], onePhoto) == ImportCounts(updated: 1))
            #expect(try await setup.run(files: files, chosen: [pedro], onePhoto) == ImportCounts(unchanged: 1))
        }
    }

    @Test func deletedMessageLosesItsPhoto() async throws {
        try await withSetup { setup in
            _ = try await setup.run(files: ["Message/Media/p/a.JPG": photo], chosen: [pedro], onePhoto)
            _ = try await setup.run(files: [:], chosen: [pedro]) {
                try $0.chat(1, pedro)
                try $0.message(1, chat: 1, type: 14)
            }
            #expect(try await setup.messages(pedro).first?.media == nil)
        }
    }

    @Test func deletedBackupIsAnError() async throws {
        try await withSetup { setup in
            _ = try await setup.run(
                files: ["Message/Media/p/a.JPG": photo], chosen: [pedro], encrypted: true, onePhoto)
            try FileManager.default.removeItem(at: setup.backups)
            let media = try #require(try await setup.messages(pedro).first?.media)
            #expect(throws: (any Error).self) { try media.data(in: setup.backups) }
        }
    }
}
