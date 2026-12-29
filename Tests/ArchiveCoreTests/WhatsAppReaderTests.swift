import Foundation
import Testing
@testable import ArchiveCore

@Suite struct WhatsAppReaderTests {
    private let pedro = "4512345678@s.whatsapp.net"
    private let group = "120363000000000001@g.us"

    private struct Result {
        var chats: [SourceChat] = []
        var messages: [SourceMessage] = []
        var summary = ReadSummary()
    }

    /// Reads every chat of an invented database.
    private func read(
        leavingOut: Set<String> = [],
        hiddenIDColumn: Bool = true,
        contacts: ((ContactsDatabase) throws -> Void)? = nil,
        calls: ((CallsDatabase) throws -> Void)? = nil,
        _ fill: (ChatDatabase) throws -> Void
    ) throws -> Result {
        try Fixtures.withTemporaryFolder { folder in
            let chatsURL = folder.appending(path: "ChatStorage.sqlite")
            let contactsURL = folder.appending(path: "ContactsV2.sqlite")
            try fill(ChatDatabase(at: chatsURL, leavingOut: leavingOut))
            try contacts?(ContactsDatabase(at: contactsURL, hasHiddenIDs: hiddenIDColumn))

            let callsURL = folder.appending(path: "CallHistory.sqlite")
            try calls?(CallsDatabase(at: callsURL))
            let reader = try WhatsAppReader(ExtractedDatabases(
                variant: .personal, chats: chatsURL, contacts: contacts == nil ? nil : contactsURL,
                calls: calls == nil ? nil : callsURL))
            var result = Result()
            result.chats = try reader.chats()
            result.summary = try reader.messages(in: Set(result.chats.map(\.jid))) { result.messages.append($0) }
            return result
        }
    }

    @Test func missingColumnStopsTheImport() {
        #expect(throws: ImportError.unfamiliarDatabase(missing: ["ZWAMESSAGE.ZSTANZAID"])) {
            try read(leavingOut: ["ZWAMESSAGE.ZSTANZAID"]) { _ in }
        }
    }

    @Test func missingTableStopsTheImport() {
        #expect(throws: ImportError.unfamiliarDatabase(
            missing: ["ZWAGROUPMEMBER.ZMEMBERJID", "ZWAGROUPMEMBER.Z_PK"])) {
            try read(leavingOut: ["ZWAGROUPMEMBER"]) { _ in }
        }
    }

    @Test func appleDatesAreConverted() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a", date: 0)
        }
        #expect(result.messages.first?.sentAt == Date(timeIntervalSince1970: 978_307_200))
        #expect(result.chats.first?.lastMessageAt == Date(timeIntervalSince1970: 978_307_200))
    }

    @Test func missingDateKeepsTheMessage() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a", date: nil)
        }
        #expect(result.messages.map(\.sentAt) == [Date(timeIntervalSince1970: 0)])
    }

    @Test func danishTextAndEmojiSurvive() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "Rødkål på Ærø 🚲\nto linjer")
        }
        #expect(result.messages.first?.text == "Rødkål på Ærø 🚲\nto linjer")
        #expect(result.messages.first?.kind == .text)
    }

    @Test func contactNameWins() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro Almeida") }) {
            try $0.chat(1, pedro, name: "Pedro")
            try $0.pushName(pedro, "PA")
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.chats.map(\.name) == ["Pedro Almeida"])
        #expect(result.messages.map(\.senderName) == ["Pedro Almeida"])
    }

    @Test func numberIsTheLastResort() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.chats.map(\.name) == ["+4512345678"])
    }

    @Test func contactIDWithoutEnding() throws {
        let result = try read(contacts: { try $0.contact("4512345678", "Pedro Almeida") }) {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.chats.map(\.name) == ["Pedro Almeida"])
    }

    @Test func hiddenIDUsesTheContact() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro Almeida", hiddenID: "99@lid") }) {
            try $0.chat(1, group, name: "Book club", isGroup: true)
            try $0.member(1, "99@lid")
            try $0.message(1, chat: 1, "a", member: 1)
        }
        #expect(result.messages.map(\.senderName) == ["Pedro Almeida"])
    }

    @Test func hiddenIDWithoutContact() throws {
        let result = try read {
            try $0.chat(1, group, name: "Book club", isGroup: true)
            try $0.member(1, "99@lid")
            try $0.message(1, chat: 1, "a", member: 1)
        }
        #expect(result.messages.map(\.senderName) == ["Unknown member"])
    }

    @Test func contactsWithoutHiddenIDColumn() throws {
        let result = try read(hiddenIDColumn: false, contacts: { try $0.contact(pedro, "Pedro Almeida") }) {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.chats.map(\.name) == ["Pedro Almeida"])
    }

    @Test func groupMessageHasItsSender() throws {
        let result = try read {
            try $0.chat(1, group, name: "Book club", isGroup: true)
            try $0.member(1, pedro)
            try $0.pushName(pedro, "PA")
            try $0.message(1, chat: 1, "a", member: 1)
            try $0.message(2, chat: 1, "b", fromMe: true)
        }
        #expect(result.chats.map(\.isGroup) == [true])
        #expect(result.messages.map(\.senderName) == ["PA", nil])
        #expect(result.messages.map(\.isFromMe) == [false, true])
    }

    @Test func captionIsTheTextOfAPhoto() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, type: 1, title: "Label")
        }
        #expect(result.messages.map(\.kind) == [.photo])
        #expect(result.messages.map(\.text) == ["Label"])
    }

    @Test func deletedHasNoText() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "secret", type: 14)
        }
        #expect(result.messages.map(\.kind) == [.deleted])
        #expect(result.messages.map(\.text) == [nil])
    }

    @Test func groupEventCodesAreNotText() throws {
        let result = try read {
            try $0.chat(1, group, name: "Book club", isGroup: true)
            try $0.message(1, chat: 1, pedro, type: 6)
            try $0.message(2, chat: 1, #"{"a":1}"#, type: 6)
            try $0.message(3, chat: 1, "admin_add", type: 6)
            try $0.message(4, chat: 1, "Books and tea", type: 6)
        }
        #expect(result.messages.map(\.kind) == [.groupEvent, .groupEvent, .groupEvent, .groupEvent])
        #expect(result.messages.map(\.text) == [nil, nil, nil, "Books and tea"])
        #expect(result.messages.map(\.senderName) == [nil, nil, nil, nil])
    }

    @Test func systemAndTemplateMessagesAreKnown() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "pedro_code", type: 10)
            try $0.message(2, chat: 1, type: 28)
            try $0.message(3, chat: 1, "Your parcel is on its way", type: 19)
        }
        #expect(result.messages.map(\.kind) == [.system, .system, .text])
        #expect(result.messages.map(\.text) == [nil, nil, "Your parcel is on its way"])
        #expect(result.summary.unknownTypes == [:])
    }

    @Test func unknownTypeIsKept() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a", type: 99)
        }
        #expect(result.messages.map(\.kind) == [.unsupported])
        #expect(result.messages.map(\.text) == ["Type 99: a"])
        #expect(result.summary.unknownTypes == [99: 1])
    }

    @Test func everyRowIsAccountedFor() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.chat(2, "status@broadcast")
            try $0.chat(3, nil)
            try $0.message(1, chat: 1, "a")
            try $0.message(2, chat: 1, "b", type: 99)
            try $0.message(3, chat: 1, type: 66)
            try $0.message(4, chat: 2, "status")
            try $0.message(5, chat: nil, "lost")
            try $0.message(6, chat: 77, "lost")
            try $0.message(7, chat: 3, "lost")
        }
        var expected = ReadSummary()
        expected.read = 7
        expected.delivered = 6
        expected.pollVotes = 1
        expected.unknownTypes = [99: 1]
        #expect(result.summary == expected)
        #expect(result.messages.count == 6)
        #expect(result.chats.map(\.messageCount) == [2, 1, 3])
        #expect(result.chats.dropFirst().map(\.name) == ["Status updates", "Messages without a chat"])
    }

    @Test func statusUpdatesAreOneChatWithTheirSenders() throws {
        let result = try read {
            try $0.chat(1, "status@broadcast")
            try $0.chat(2, "351911111111@status")
            try $0.message(1, chat: 1, "a", date: 1)
            try $0.message(2, chat: 2, "b", date: 2)
            try $0.database.execute("UPDATE ZWAMESSAGE SET ZFROMJID = ? WHERE Z_PK = 1", [.text(pedro)])
        }
        #expect(result.chats.map(\.messageCount) == [2])
        #expect(result.chats.first?.lastMessageAt == Date(timeIntervalSinceReferenceDate: 2))
        #expect(result.messages.map(\.senderName) == ["+4512345678", "+351911111111"])
    }

    @Test func onlyChosenChatsAreRead() throws {
        try Fixtures.withTemporaryFolder { folder in
            let url = folder.appending(path: "ChatStorage.sqlite")
            let database = try ChatDatabase(at: url)
            try database.chat(1, pedro)
            try database.chat(2, group, name: "Book club", isGroup: true)
            try database.message(1, chat: 1, "chosen", date: 1)
            try database.message(2, chat: 2, "not chosen", date: 2)
            let reader = try WhatsAppReader(ExtractedDatabases(variant: .personal, chats: url, contacts: nil))
            #expect(try reader.chats().map(\.jid) == [group, pedro])

            var texts: [String?] = []
            let summary = try reader.messages(in: [pedro]) { texts.append($0.text) }
            #expect(texts == ["chosen"])
            #expect(summary.read == 1)

            try database.chat(3, "status@broadcast")
            try database.message(3, chat: 3, "status")
            try database.message(4, chat: nil, "lost")
            let more = try reader.messages(in: [pedro]) { _ in }
            #expect(more.read == 3)
            #expect(more.delivered == 1)
            #expect(more.statusUpdates == 1)
            #expect(more.withoutChat == 1)
        }
    }

    @Test func missingMessageIDGetsAStableKey() throws {
        func keys() throws -> [String] {
            try read {
                try $0.chat(1, pedro)
                try $0.message(1, chat: 1, "a", stanza: .some(nil))
                try $0.message(2, chat: 1, "b", stanza: .some(nil))
                try $0.message(3, chat: 1, "b", stanza: .some(nil))
            }.messages.map(\.key)
        }
        let first = try keys()
        #expect(Set(first).count == 3)
        #expect(try keys() == first)
    }

    @Test func repliesAndForwardsAreRead() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "question")
            // Field 1 as a number, field 2 with 2 bytes, field 5 "ID1", field 17 with 2.
            try $0.message(2, chat: 1, "answer", metadata: "0801" + "1202FFFF" + "2A03494431" + "880102")
            try $0.message(3, chat: 1, "sent on", metadata: "880101")
            try $0.message(4, chat: 1, nil, type: 14, metadata: "2A03494431")
        }
        #expect(result.messages.map(\.replyTo) == [nil, "ID1", nil, nil])
        #expect(result.messages.map(\.isForwarded) == [false, true, true, false])
        #expect(result.summary.found[.replies] == 1)
        #expect(result.summary.found[.forwarded] == 2)
    }

    @Test(arguments: [
        "", "2A", "2A05494431", "2AFFFFFFFFFFFFFFFFFF01", "2A02FFFE", "2A00", "FFFFFFFFFFFFFFFFFFFFFF", "09", "0D01", "07",
    ])
    func damagedMetadataIsNoReply(hex: String) {
        let bytes = stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! }
        let link = WhatsAppFormats.link(Data(bytes))
        #expect(link.replyTo == nil)
        #expect(!link.isForwarded)
    }

    @Test func groupMembersHaveNamesAndNumbers() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro Almeida", hiddenID: "77") }) {
            try $0.chat(1, group, name: "Book club", isGroup: true)
            try $0.chat(2, pedro)
            try $0.member(1, "77@lid", chat: 1)
            try $0.member(2, pedro, chat: 1)
            try $0.member(3, "351911111111@s.whatsapp.net", chat: 1)
            try $0.member(4, "99@lid", chat: 1)
            try $0.message(1, chat: 1, "a", date: 2)
            try $0.message(2, chat: 2, "b", date: 1)
        }
        #expect(result.chats.map(\.members) == [[
            SourceMember(jid: pedro, name: "Pedro Almeida"),
            SourceMember(jid: "351911111111@s.whatsapp.net", name: "+351911111111"),
            SourceMember(jid: "99@lid", name: "Unknown member"),
        ], []])
    }

    @Test func chatsAreReadWithoutTheExtraColumns() throws {
        let result = try read(leavingOut: [
            "ZWAMEDIAITEM.ZMETADATA", "ZWAGROUPMEMBER.ZCHATSESSION", "ZWAMESSAGEINFO", "ZWAMESSAGE.ZFROMJID",
            "ZWAMESSAGE.ZSTARRED", "ZWAMESSAGE.ZPUSHNAME", "ZWAMESSAGE.ZMESSAGEINFO", "ZWAMEDIAITEM.ZVCARDNAME",
            "ZWAMEDIAITEM.ZVCARDSTRING", "ZWAMEDIAITEM.ZLATITUDE", "ZWAMEDIAITEM.ZLONGITUDE",
        ]) {
            try $0.chat(1, group, isGroup: true)
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.messages.map(\.text) == ["a"])
        #expect(result.chats.map(\.members) == [[]])
    }

    @Test func reactionsHaveNamesInOrder() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro") }) {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
            try $0.receipt(1, Packed.message(7,
                Packed.message(2, Packed.text(1, "K2"), Packed.text(2, "👍"), Packed.number(3, 2_000)),
                Packed.message(1, Packed.text(1, "K1"), Packed.text(2, pedro), Packed.text(3, "❤️"), Packed.number(4, 1_000)),
                Packed.message(1, Packed.text(1, "K3"), Packed.text(2, pedro), Packed.text(3, "")))) // Taken back.
            try $0.message(2, chat: 1, "b")
            try $0.receipt(2, Packed.message(7, Packed.message(3, Packed.message(1, Packed.text(1, "🚲"), Packed.number(2, 12)))))
            try $0.message(3, chat: 1, "c")
            try $0.receipt(3, Packed.message(2, Packed.text(1, "x")))
        }
        #expect(result.messages.map(\.reactions) == ["❤️ Pedro, 👍 You", "🚲 12", nil])
        #expect(result.summary.found == [.reactions: 2])
    }

    @Test func pollsShowWhoChoseWhat() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro", hiddenID: "77") }) {
            try $0.chat(1, group, isGroup: true)
            try $0.message(1, chat: 1, "Which book?", type: 46)
            try $0.receipt(1, Packed.message(8,
                Packed.text(2, "Which book?"), Packed.message(3, Packed.text(1, "The lighthouse")),
                Packed.message(3, Packed.text(1, "The windmill")), Packed.message(3, Packed.text(1, "Neither")),
                Packed.message(5, Packed.number(1, 0), Packed.number(1, 1), Packed.text(4, "77@lid")),
                Packed.message(6, Packed.number(1, 1), Packed.number(1, 9))))
            try $0.message(2, chat: 1, "Old poll", type: 46)
        }
        #expect(result.messages.map(\.text) == [
            "Which book?\n• The lighthouse: Pedro\n• The windmill: Pedro, You\n• Neither", "Old poll",
        ])
        #expect(result.summary.found == [.polls: 1])
    }

    @Test func contactsPlacesAndBusinessMessagesHaveText() throws {
        let cards = "BEGIN:VCARD\r\nN:Sousa;Maria;;;\r\nFN:Maria Sousa\\, Lisbon\r\nitem1.TEL;waid=351911111111:+351 911 111 111\r\n"
            + "EMAIL:maria@\r\n example.com\r\nEND:VCARD_$!<VCard-Separator>!$_BEGIN:VCARD\nFN:Jens\nEND:VCARD"
        let result = try read {
            try $0.chat(1, pedro)
            for (id, type) in [(1, 4), (2, 4), (3, 5), (4, 5), (5, 19)] as [(Int64, Int64)] {
                try $0.message(id, chat: 1, type: type, title: id == 3 ? "The lighthouse" : "", metadata: id == 5
                    ? Packed.message(24, Packed.message(1, Packed.text(6, "Your parcel is on its way"),
                        Packed.message(8, Packed.message(2, Packed.text(1, "Follow it"), Packed.text(2, "https://example.com")))))
                    : nil)
            }
            try $0.database.execute("UPDATE ZWAMEDIAITEM SET ZVCARDNAME = 'x', ZVCARDSTRING = ? WHERE ZMESSAGE = 1", [.text(cards)])
            try $0.database.execute("UPDATE ZWAMEDIAITEM SET ZVCARDNAME = 'Only a name' WHERE ZMESSAGE = 2")
            try $0.database.execute("UPDATE ZWAMEDIAITEM SET ZLATITUDE = 38.5, ZLONGITUDE = -9.25 WHERE ZMESSAGE = 3")
        }
        #expect(result.messages.map(\.text) == [
            "Maria Sousa, Lisbon: +351 911 111 111, maria@example.com\nJens", "Only a name",
            "The lighthouse\n38.50000, -9.25000", nil, "Your parcel is on its way\n[Follow it]\nhttps://example.com",
        ])
        #expect(result.summary.found == [.contacts: 2, .places: 1, .business: 1])
    }

    @Test func editedAndStarredAreMarked() throws {
        let result = try read {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
            try $0.message(2, chat: 1, "b")
            // Field 7 with one byte, then field 1 only.
            try $0.database.execute("UPDATE ZWAMESSAGE SET ZPUSHNAME = 'OgEB', ZSTARRED = 1 WHERE Z_PK = 1")
            try $0.database.execute("UPDATE ZWAMESSAGE SET ZPUSHNAME = 'CAE=', ZSTARRED = 0 WHERE Z_PK = 2")
        }
        #expect(result.messages.map(\.isEdited) == [true, false])
        #expect(result.messages.map(\.isStarred) == [true, false])
    }

    @Test func callsAreShownInTheirChat() throws {
        let result = try read(contacts: { try $0.contact(pedro, "Pedro", hiddenID: "77") }, calls: {
            try $0.call(1, with: pedro, stanza: "ID1", outcome: 1)
            try $0.call(2, with: "77@lid", stanza: "ELSEWHERE", date: 50, seconds: 724, isVideo: true, isIncoming: false)
            try $0.call(3, with: "4599999999@s.whatsapp.net", stanza: "NOCHAT")
            try $0.call(4, with: pedro, stanza: nil, date: 60, outcome: 4, group: group)
            try $0.call(5, with: pedro, stanza: "GROUP2", date: 70, seconds: 3_725, group: group)
        }) {
            try $0.chat(1, pedro)
            try $0.chat(2, group, isGroup: true)
            try $0.message(1, chat: 1, type: 59)
            try $0.message(2, chat: 1, type: 59)
            try $0.message(3, chat: 2, "a")
        }
        #expect(result.messages.map(\.text) == [
            "Missed voice call", "Call", "a", "Voice call, declined", "Video call, 12:04", "Voice call, 1:02:05",
        ])
        #expect(result.messages.map(\.kind) == [.call, .call, .text, .call, .call, .call])
        #expect(result.messages.map(\.chatJID) == [pedro, pedro, group, group, pedro, group])
        #expect(result.messages.map(\.senderName) == ["Pedro", "Pedro", "Unknown member", "Pedro", nil, "Pedro"])
        #expect(result.summary.found == [.calls: 5])
        #expect(result.summary.callsWithoutChat == 1)
        #expect(result.summary.read == 6)
        #expect(result.summary.delivered == 6)
        #expect(result.summary.unknownTypes.isEmpty)
    }

    @Test func unknownCallListLeavesTheChatsAlone() throws {
        let result = try read(calls: { try $0.database.execute("DROP TABLE ZWACDCALLEVENT") }) {
            try $0.chat(1, pedro)
            try $0.message(1, chat: 1, "a")
        }
        #expect(result.messages.map(\.text) == ["a"])
    }
}
