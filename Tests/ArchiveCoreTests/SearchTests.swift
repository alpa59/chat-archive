import Foundation
import Testing
@testable import ArchiveCore

@Suite struct SearchTests {
    /// Imports the texts into one chat and returns those a search finds, newest first.
    private func found(_ text: String, in texts: [String]) async throws -> [String?] {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages(
                texts.enumerated().map { Fixtures.message("\($0.offset)", $0.element, date: Double($0.offset)) },
                into: store)
            guard let query = SearchQuery(text) else { return [] }
            let hits = try await store.search(query, filter: SearchFilter())
            guard let chat = hits.first?.chat.id else { return [] }
            let messages = try await store.hits(query, filter: SearchFilter(), chat: chat, before: nil, limit: 100)
            #expect(messages.count == hits.first?.count)
            #expect(messages.first == hits.first?.latest)
            return messages.map(\.text)
        }
    }

    @Test func allWordsInAnyOrder() async throws {
        #expect(try await found("april lighthouse", in: ["2 tickets lighthouse in April", "lighthouse in May"])
            == ["2 tickets lighthouse in April"])
    }

    @Test func lastWordMatchesTheStart() async throws {
        #expect(try await found("light", in: ["lighthouse april"]) == ["lighthouse april"])
        #expect(try await found("light april", in: ["lighthouse april"]) == [])
    }

    @Test func accentsBothWays() async throws {
        #expect(try await found("rodkal", in: ["rødkål"]) == ["rødkål"])
        #expect(try await found("rødkål", in: ["rodkal"]) == ["rodkal"])
    }

    @Test(arguments: ["\"", "a*", "-", "NOT", "a AND b", "(", "price:", "body:x", "a^2", "x' OR 1=1 --", "%", "NEAR(a b)"])
    func specialCharactersAreSafe(text: String) async throws {
        #expect(try await found(text, in: ["something else"]) == [])
    }

    @Test func operatorsAreWords() async throws {
        #expect(try await found("not", in: ["not today", "today"]) == ["not today"])
        #expect(try await found("a AND b", in: ["a and b", "a b"]) == ["a and b"])
    }

    @Test func punctuationOnlyIsNoQuery() {
        #expect(SearchQuery("  ?! ") == nil)
        #expect(SearchQuery("") == nil)
        #expect(SearchQuery("Rødkål, 2 tickets")?.words == ["rodkal", "2", "tickets"])
    }

    @Test func numbersAndPrices() async throws {
        #expect(try await found("2400", in: ["EUR 2400/week", "EUR 12400/week"]) == ["EUR 2400/week"])
    }

    @Test func scriptsWithoutSpaces() async throws {
        #expect(try await found("灯塔", in: ["我们要去灯塔吗", "你好"]) == ["我们要去灯塔吗"])
        #expect(try await found("ทะเล", in: ["อยากไปทะเลกัน"]) == ["อยากไปทะเลกัน"])
        #expect(try await found("灯塔 april", in: ["April 我们要去灯塔吗", "灯塔"]) == ["April 我们要去灯塔吗"])
    }

    @Test func countsAreComplete() async throws {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages(
                (1...700).map { Fixtures.message("\($0)", "lighthouse \($0)", date: Double($0)) }, into: store)
            let query = try #require(SearchQuery("lighthouse"))
            let hits = try await store.search(query, filter: SearchFilter())
            #expect(hits.map(\.count) == [700])
            #expect(hits.first?.chat.messageCount == 700)

            let chat = try #require(hits.first).chat.id
            let page = try await store.hits(query, filter: SearchFilter(), chat: chat, before: nil, limit: 100)
            let next = try await store.hits(
                query, filter: SearchFilter(), chat: chat, before: page.last?.id, limit: 100)
            #expect(page.last?.text == "lighthouse 601")
            #expect(next.first?.text == "lighthouse 600")
        }
    }

    @Test func newestChatFirst() async throws {
        try await Fixtures.withStore { store, _ in
            try await Fixtures.importMessages([
                Fixtures.message("1", "boat", chat: "old", date: 1),
                Fixtures.message("2", "boat", chat: "new", date: 5),
                Fixtures.message("3", "bird", chat: "old", date: 9),
            ], into: store)
            let hits = try await store.search(#require(SearchQuery("boat")), filter: SearchFilter())
            #expect(hits.map(\.chat.jid) == ["new", "old"])
        }
    }

    @Test func filtersCombine() async throws {
        try await Fixtures.withStore { store, _ in
            for phone in ["PHONE-1", "PHONE-2"] {
                try await Fixtures.importMessages(["a", "b"].flatMap { chat in
                    [10.0, 20, 30].map { Fixtures.message("\($0)", "boat", chat: chat, date: $0) }
                }, into: store, from: Fixtures.backupInfo(deviceID: phone))
            }
            let query = try #require(SearchQuery("boat"))
            let phone = try #require(try await store.phones().first).id
            let chat = try #require(try await store.chats(phone: phone).first { $0.jid == "b" }).id
            func count(_ filter: SearchFilter) async throws -> Int {
                try await store.search(query, filter: filter).map(\.count).reduce(0, +)
            }
            let from = Date(timeIntervalSinceReferenceDate: 20)
            let to = Date(timeIntervalSinceReferenceDate: 30)
            #expect(try await count(SearchFilter()) == 12)
            #expect(try await count(SearchFilter(phoneID: phone)) == 6)
            #expect(try await count(SearchFilter(phoneID: phone, chatID: chat)) == 3)
            #expect(try await count(SearchFilter(from: from)) == 8)
            #expect(try await count(SearchFilter(phoneID: phone, chatID: chat, from: from, to: to)) == 1)
            let hits = try await store.hits(
                query, filter: SearchFilter(from: from, to: to), chat: chat, before: nil, limit: 10)
            #expect(hits.map(\.sentAt) == [from])
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PERF"] == "1"))
    func fastOnAHalfMillion() async throws {
        let words = ["boat", "lighthouse", "music", "garden", "april", "rødkål", "tomorrow", "please", "2400", "ok"]
        try await Fixtures.withStore { store, _ in
            let chats = (0..<200).map {
                SourceChat(jid: "\($0)", name: "Chat \($0)", isGroup: false, messageCount: 0, lastMessageAt: nil)
            }
            let clock = ContinuousClock()
            let importing = try await clock.measure {
                _ = try await store.importMessages(
                    from: Fixtures.backupInfo(), sources: [ImportSource(variant: .personal, chats: chats)]
                ) { _, deliver in
                    for number in 0..<500_000 {
                        let text = (0..<8).map { words[(number / (1 + $0 * 3) + $0) % words.count] }
                            .joined(separator: " ") + (number % 5_000 == 0 ? " zanzibar" : "") + " n\(number)"
                        try deliver(Fixtures.message(
                            "\(number)", text, chat: "\(number % 200)", date: Double(number)))
                    }
                    return ReadSummary()
                }
            }
            print("import: \(importing)")
            for text in ["zanzibar", "lighthouse april", "b", "灯塔"] {
                let query = try #require(SearchQuery(text))
                var times: [Duration] = []
                var count = 0
                for _ in 0..<3 {
                    times.append(try await clock.measure {
                        count = try await store.search(query, filter: SearchFilter()).map(\.count).reduce(0, +)
                    })
                }
                print("search \(text): \(count) hits, \(times)")
                #expect(times.max()! < .milliseconds(300), "\(text)")
            }
        }
    }
}
