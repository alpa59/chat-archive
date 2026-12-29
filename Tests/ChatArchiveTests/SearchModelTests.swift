import Foundation
import Testing
@testable import ArchiveCore
@testable import ChatArchive

@MainActor @Suite struct SearchModelTests {
    /// Chat "a" has 1,000 messages "m1"... one minute apart from 1 March 2026 00:00 local time, every 100th with "boat".
    /// Chat "b" has one newer message without it.
    private func withModel(_ body: (SearchModel) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchModelTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try ArchiveStore(folder: folder)
        let start = day(1)
        let chats = ["a", "b"].map {
            SourceChat(jid: $0, name: $0, isGroup: false, messageCount: 0, lastMessageAt: nil)
        }
        let backup = BackupInfo(
            folder: folder, deviceID: "PHONE-1", deviceName: "Test iPhone", iosVersion: "19.2", finishedAt: .now,
            isEncrypted: false)
        _ = try await store.importMessages(
            from: backup, sources: [ImportSource(variant: .personal, chats: chats)]
        ) { _, deliver in
            for number in 1...1_000 {
                try deliver(SourceMessage(
                    key: "\(number) in a", chatJID: "a", sentAt: start + Double(number) * 60, isFromMe: false,
                    senderName: "a", kind: .text, text: "m\(number)" + (number % 100 == 0 ? " boat" : ""),
                    replyTo: number == 1_000 ? "5" : nil))
            }
            try deliver(SourceMessage(
                key: "x", chatJID: "b", sentAt: start + 100_000, isFromMe: true, senderName: nil, kind: .text,
                text: "newest"))
            return ReadSummary()
        }
        let model = SearchModel(store: store)
        await model.reload()
        try await body(model)
    }

    private func day(_ number: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: number))!
    }

    @Test func withoutAWordAllChatsAreListed() async throws {
        try await withModel { model in
            #expect(model.rows.map(\.chat.jid) == ["b", "a"])
            #expect(model.rows.map(\.count) == [1, 1_000])
        }
    }

    @Test func opensAtTheNewestHit() async throws {
        try await withModel { model in
            model.text = "boat"
            await model.update()
            #expect(model.rows.map(\.chat.jid) == ["a"])
            #expect(model.rows.map(\.count) == [10])
            await model.open(try #require(model.rows.first).chat)
            #expect(model.currentHit?.text == "m1000 boat")
            #expect(model.hitPosition == 10)
            await model.previousHit()
            #expect(model.currentHit?.text == "m900 boat")
            #expect(model.hitPosition == 9)
            #expect(model.messages.contains { $0.text == "m900 boat" })
            await model.nextHit()
            await model.nextHit()
            #expect(model.currentHit?.text == "m1000 boat")
        }
    }

    @Test func jumpsToTheOriginalAndBack() async throws {
        try await withModel { model in
            model.text = "boat"
            await model.update()
            await model.open(try #require(model.rows.first).chat)
            await model.jump(to: try #require(model.messages.last?.original))
            let original = try #require(model.messages.first { $0.id == model.marked })
            #expect(original.text == "m5")
            #expect(model.target?.message == original.id)
            #expect(model.hitPosition == 10)
            await model.jump(to: try #require(original.answers.first))
            #expect(model.messages.first { $0.id == model.marked }?.text == "m1000 boat")
            await model.previousHit()
            #expect(model.marked == model.currentHit?.id)
        }
    }

    @Test func pagesInBothDirectionsWithoutGaps() async throws {
        try await withModel { model in
            model.text = "m500"
            await model.update()
            await model.open(try #require(model.rows.first).chat)
            for _ in 0..<12 {
                await model.loadEarlier()
                await model.loadLater()
            }
            #expect(model.messages.count == 1_000)
            #expect(model.messages.first?.text == "m1")
            #expect(model.messages.last?.text == "m1000 boat")
            #expect(Set(model.messages.map(\.id)).count == 1_000)
        }
    }

    @Test func chosenLastDayIsIncluded() async throws {
        try await withModel { model in
            model.text = "boat"
            model.toDay = day(1)
            await model.update()
            #expect(model.rows.map(\.count) == [10])
            model.fromDay = day(2)
            model.toDay = nil
            await model.update()
            #expect(model.rows.isEmpty)
            #expect(model.hasFilter)
            model.clearFilters()
            await model.update()
            #expect(model.rows.map(\.count) == [10])
        }
    }

    @Test func olderAnswersAreDropped() async throws {
        try await withModel { model in
            model.text = "boat"
            model.textChanged()
            model.text = "newest"
            model.textChanged()
            try await Task.sleep(for: .milliseconds(600))
            #expect(model.rows.map(\.chat.jid) == ["b"])
            #expect(model.words == ["newest"])
        }
    }

    @Test func reloadKeepsTheOpenChat() async throws {
        try await withModel { model in
            model.text = "boat"
            await model.update()
            await model.open(try #require(model.rows.first).chat)
            await model.reload()
            #expect(model.openChat?.jid == "a")
            #expect(model.currentHit?.text == "m1000 boat")
        }
    }

    @Test func deletingThePhoneEmptiesTheScreen() async throws {
        try await withModel { model in
            await model.open(try #require(model.rows.first).chat)
            await model.deletePhone(try #require(model.phones.first))
            #expect(model.phones.isEmpty)
            #expect(model.rows.isEmpty)
            #expect(model.openChat == nil)
            #expect(model.messages.isEmpty)
        }
    }
}
