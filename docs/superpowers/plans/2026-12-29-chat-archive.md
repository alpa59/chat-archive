# Chat Archive Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A fully local Mac app that guides its owner through backing up an iPhone in Finder, imports the WhatsApp chats and searches them.

**Architecture:** A Swift package with a UI-free library, `ArchiveCore` (backup reading, WhatsApp parsing, archive, search, step logic), and a SwiftUI executable, `ChatArchive`. A script wraps the executable in a sandboxed `.app` with no network entitlement. All rules live in `ArchiveCore` and are tested against invented databases.

**Tech Stack:** Swift 6, SwiftUI, SQLite3 with FTS5, CryptoKit, IOKit, LocalAuthentication, Swift Testing. All ship with macOS and Xcode.

**Spec:** `docs/superpowers/specs/2026-12-29-chat-archive-design.md`

## Global Constraints

- macOS 15 or later, Apple silicon. Built from the command line, no Xcode project.
- No third-party packages. `Package.swift` has no `dependencies`.
- Entitlements are exactly `com.apple.security.app-sandbox`, `com.apple.security.files.user-selected.read-only` and `com.apple.security.files.bookmarks.app-scope`. Never a `com.apple.security.network.*` one.
- Bundle identifier `local.chat-archive`, app name `Chat Archive`.
- Never open a file inside an iPhone backup with SQLite. Copy it to the temporary folder first and open the copy.
- Never log, print or put in an error: message text, names, numbers, JIDs, device names or file paths.
- Tests use invented data only. **Never read, list or ask for the owner's real backups or chats.** The owner runs every real-phone check and reports only counts and error reports.
- Message text and names are shown with `Text(verbatim:)`, never as Markdown or links.
- Every SQL value is bound, never put into the SQL string.
- Look and wording follow the spec's "How it looks" and "Problems the app names" word for word.

## Review Focus

1. A search containing quotes, `*`, `-`, `AND` or only punctuation: finds the literal words or nothing, never an error. (Task 6)
2. Chinese, Japanese or Thai text, which has no spaces: found anywhere in the message. (Task 6)
3. A group member known only by a hidden `@lid` ID: gets the contact's name when the contacts file links them, otherwise "Unknown member", never a raw ID. (Task 4)
4. The newest messages are still in the database's `-wal` file: they are imported too. (Task 3)
5. The phone is unplugged or the backup is still running when the app looks: it keeps waiting and does not read a half-finished backup. (Task 2)

## File Structure

```
Package.swift
CLAUDE.md                       rules for Claude in this repo
README.md                       how to build, use and delete
packaging/Info.plist, ChatArchive.entitlements
scripts/build-app.sh            builds, signs and checks dist/Chat Archive.app
Sources/ArchiveCore/
  SQLiteDatabase.swift          small wrapper: open, bind, step, transaction
  BackupLocator.swift           lists backups and their state
  BackupExtractor.swift         finds WhatsApp's files, makes working copies
  WhatsAppReader.swift          database layout check, chats, messages, names
  Models.swift                  shared value types
  ArchiveStore.swift            the archive: import, browse, delete
  TextFolding.swift             accents, case, highlight ranges
  SearchQuery.swift             query text to FTS5 or substring search
  ImportSteps.swift             the five steps as pure state
  ImportService.swift           runs one import from backup to archive
  DiagnosticReport.swift        the safe error report
Sources/ChatArchive/
  ChatArchiveApp.swift, SelfCheck.swift, LockView.swift, Theme.swift
  PhoneWatcher.swift, BackupFolderAccess.swift
  Import/ (one view per step), Search/ (sidebar, results, conversation)
Tests/ArchiveCoreTests/
  Fixtures.swift                builds invented backups in a temporary folder
  one test file per ArchiveCore file
```

---

### Task 1: A sandboxed app that can read the backup folder and nothing else

This is the gate: if a sandboxed app cannot read the folder, stop and ask the owner before Task 2.

**Files:**
- Create: `Package.swift`, `.gitignore`, `CLAUDE.md`, `packaging/Info.plist`, `packaging/ChatArchive.entitlements`, `scripts/build-app.sh`, `Sources/ArchiveCore/Models.swift`, `Sources/ChatArchive/ChatArchiveApp.swift`, `Sources/ChatArchive/SelfCheck.swift`, `Sources/ChatArchive/BackupFolderAccess.swift`

**Interfaces:**
- Produces:
  - `scripts/build-app.sh` leaves a signed `dist/Chat Archive.app`
  - `@MainActor final class BackupFolderAccess` with `func requestAccess() -> URL?` (open panel) and `func withAccess<T>(_ body: (URL) throws -> T) throws -> T?` (nil when no folder has been granted)

- [ ] **Step 1: Create the package.** Library `ArchiveCore`, executable `ChatArchive` depending on it, test target `ArchiveCoreTests`; `swift-tools-version: 6.0`, `platforms: [.macOS(.v15)]`. `.gitignore` holds `.build/`, `dist/`, `.DS_Store`, `*.sqlite*`, `*.db`, `Manifest.*`, `MobileSync/`.
- [ ] **Step 2: Write `CLAUDE.md`.** The Global Constraints above, the commands (`swift build`, `swift test`, `scripts/build-app.sh`) and a link to the spec.
- [ ] **Step 3: Write `SelfCheck.swift`.** With the argument `--self-check` the program opens a TCP socket to `127.0.0.1` port 9, prints `network: blocked` when `connect` fails with `EPERM` and `network: ALLOWED` otherwise, then exits 0 or 1. No window opens.
- [ ] **Step 4: Write `scripts/build-app.sh`** (`set -euo pipefail`): release build, assemble the bundle, `codesign --force --sign - --entitlements packaging/ChatArchive.entitlements`, then fail if `codesign -d --entitlements - --xml` contains `com.apple.security.network` or if the bundled program's `--self-check` fails.
- [ ] **Step 5: Run it.** Run: `scripts/build-app.sh`. Expected: last line `network: blocked`, exit 0.
- [ ] **Step 6: Prove the check can fail.** Add `com.apple.security.network.client` to the entitlements and run again. Expected: the script fails. Remove it and run again. Expected: passes.
- [ ] **Step 7: Implement `BackupFolderAccess`.** An `NSOpenPanel` for folders, starting at `<real home>/Library/Application Support/MobileSync/Backup`. Inside the sandbox `NSHomeDirectory()` is the container, so take the real home from `getpwuid(getuid())`. Store a read-only security-scoped bookmark in `UserDefaults`; `withAccess` resolves it and balances `startAccessingSecurityScopedResource` with `stop`. A stale or unreadable bookmark counts as no access. Ad-hoc signing changes with each build, so a rebuild may ask for the folder again.
- [ ] **Step 8: Temporary window** with "Choose backup folder" and a line saying `Can read: yes` or `Can read: no` (from `FileManager.contentsOfDirectory`, showing no names).
- [ ] **Step 9: Owner check.** Ask the owner to open the app, choose the folder, and say which line shows; then quit, reopen, and say it again. Expected: yes both times. If no: have them allow Chat Archive under System Settings > Privacy & Security > Full Disk Access and repeat. If still no: **stop**, report it, and do not remove the sandbox without the owner's decision.
- [ ] **Step 10: Commit.** `git commit -m "feat: sandboxed app shell without network access"`

---

### Task 2: Find backups and know their state

**Files:**
- Create: `Sources/ArchiveCore/BackupLocator.swift`, `Tests/ArchiveCoreTests/Fixtures.swift`, `Tests/ArchiveCoreTests/BackupLocatorTests.swift`

**Interfaces:**
- Produces:
  - `struct BackupInfo: Equatable, Sendable { let folder: URL; let deviceID: String; let deviceName: String; let iosVersion: String; let finishedAt: Date?; let isEncrypted: Bool }`
  - `enum BackupLocator { static func backups(in root: URL) throws -> [BackupInfo] }`, newest first, unfinished last
  - `extension BackupInfo { func matches(usbSerial: String) -> Bool }`
  - `Fixtures.makeBackup(in root: URL, deviceID: String = "00008110-000A1B2C3D4E5F60", name: String = "Test iPhone", finished: Date? = .now, encrypted: Bool = false) throws -> URL`

Sources: `Info.plist` (`Device Name`, `Product Version`, `Unique Identifier`), `Status.plist` (`SnapshotState`, `Date`), `Manifest.plist` (`IsEncrypted`).

- [ ] **Step 1: Write the failing tests**

```swift
@Test func finishedBackupIsRead()            // finishedAt == date in Status.plist, isEncrypted == false, name "Test iPhone"
@Test func runningBackupHasNoFinishDate()    // SnapshotState "uploading" -> finishedAt == nil
@Test func missingStatusFileIsUnfinished()   // no Status.plist -> listed, finishedAt == nil
@Test func encryptedBackupIsFlagged()        // IsEncrypted true -> isEncrypted == true
@Test func unrelatedFoldersAreIgnored()      // a folder without Info.plist and a loose file -> []
@Test func newestFirstUnfinishedLast()       // dates 1 Jan, 3 Jan, nil -> [3 Jan, 1 Jan, nil]
@Test func usbSerialMatchesWithoutDash()     // "00008110000A1B2C3D4E5F60" matches "00008110-000A1B2C3D4E5F60"; case ignored
```

- [ ] **Step 2: Run** `swift test --filter BackupLocatorTests`. Expected: FAIL, `BackupLocator` not found.
- [ ] **Step 3: Implement.** Finished means `SnapshotState == "finished"`. One unreadable backup folder must not hide the others.
- [ ] **Step 4: Run** the same command. Expected: PASS, 7 tests.
- [ ] **Step 5: Commit.** `git commit -m "feat: list iPhone backups and their state"`

---

### Task 3: Get WhatsApp's databases out of a backup

**Files:**
- Create: `Sources/ArchiveCore/SQLiteDatabase.swift`, `Sources/ArchiveCore/BackupExtractor.swift`, `Tests/ArchiveCoreTests/BackupExtractorTests.swift`
- Modify: `Tests/ArchiveCoreTests/Fixtures.swift`

**Interfaces:**
- Consumes: `BackupInfo`, `Fixtures.makeBackup`
- Produces:
  - `final class SQLiteDatabase` with `init(url: URL, readOnly: Bool) throws`, `execute(_ sql: String, _ values: [SQLiteValue] = []) throws`, `query(_ sql: String, _ values: [SQLiteValue] = [], row: (SQLiteRow) throws -> Void) throws`, `transaction(_ body: () throws -> Void) throws`, `columns(of table: String) throws -> Set<String>` (empty when there is no such table)
  - `enum SQLiteValue: Sendable { case null, integer(Int64), real(Double), text(String) }`
  - `struct SQLiteRow` with `int(_:) -> Int64?`, `double(_:) -> Double?`, `text(_:) -> String?` by column index
  - `enum WhatsAppVariant: String, CaseIterable, Sendable { case personal, business; var domain: String }`
  - `struct ExtractedDatabases { let variant: WhatsAppVariant; let chats: URL; let contacts: URL? }`
  - `enum BackupExtractor { static func extract(from: BackupInfo, to workFolder: URL) throws -> [ExtractedDatabases] }`
  - `enum ImportError: Error, Equatable { case backupUnfinished, backupEncrypted, chatsMissing, whatsAppNotFound, unfamiliarDatabase(missing: [String]), notEnoughSpace(neededBytes: Int64), unreadable(code: Int32) }`

- [ ] **Step 1: Extend the fixture:** `Fixtures.addFile(_ data: Data, domain: String, path: String, to backup: URL) throws` writes the file under its ID and adds its row to `Manifest.db`. The ID is the SHA-1 of `"\(domain)-\(path)"` in lowercase hex.
- [ ] **Step 2: Write the failing tests**

```swift
@Test func fixtureUsesApplesFileID()
// personal domain + "ChatStorage.sqlite" -> "7c7fba66680ef796b916b067077cc246adacf01d"
// business domain + "ChatStorage.sqlite" -> "724bd3b98b18518b455a87c1f3ac3a0d189c4466"
@Test func copiesChatsAndContacts()            // both copied, backup folder's files byte-identical afterwards
@Test func contactsAreOptional()               // contacts == nil, no error
@Test func bothVariantsAreReturned()           // [.personal, .business]
@Test func walFileComesAlong()                 // a row only in ChatStorage.sqlite-wal can be read from the copy
@Test func encryptedBackupIsRefused()          // throws .backupEncrypted before opening Manifest.db
@Test func unfinishedBackupIsRefused()         // throws .backupUnfinished
@Test func whatsAppWithoutChats()              // domain has other files -> throws .chatsMissing
@Test func noWhatsApp()                        // throws .whatsAppNotFound
@Test func tooLittleSpace()                    // free space passed in as 10 bytes -> throws .notEnoughSpace
```

- [ ] **Step 3: Run** `swift test --filter BackupExtractorTests`. Expected: FAIL.
- [ ] **Step 4: Implement.** Copy `Manifest.db` to `workFolder` and query the copy. Copy `ChatStorage.sqlite` and `ContactsV2.sqlite` with any `-wal` and `-shm` listed beside them, giving the copies matching names. Free space is an `extract` parameter with a default that asks the volume, so the test can set it. `SQLiteDatabase` sets a 5 s busy timeout and turns every non-OK result into `ImportError.unreadable(code:)` with no SQL text.
- [ ] **Step 5: Run** again. Expected: PASS, 10 tests.
- [ ] **Step 6: Commit.** `git commit -m "feat: copy WhatsApp databases out of a backup"`

---

### Task 4: Read chats, messages and names

**Files:**
- Create: `Sources/ArchiveCore/WhatsAppReader.swift`, `Tests/ArchiveCoreTests/WhatsAppReaderTests.swift`
- Modify: `Sources/ArchiveCore/Models.swift`, `Tests/ArchiveCoreTests/Fixtures.swift`

**Interfaces:**
- Consumes: `SQLiteDatabase`, `ExtractedDatabases`, `ImportError`
- Produces:
  - `struct SourceChat: Equatable, Sendable { let jid: String; let name: String; let isGroup: Bool; let messageCount: Int; let lastMessageAt: Date? }`
  - `enum MessageKind: String, Sendable { case text, photo, video, voice, contact, location, groupEvent, link, document, gif, deleted, sticker, poll, unsupported }`
  - `struct SourceMessage: Equatable, Sendable { let key: String; let chatJID: String; let sentAt: Date; let isFromMe: Bool; let senderName: String?; let kind: MessageKind; let text: String? }`
  - `struct ReadSummary: Equatable, Sendable { var read = 0; var delivered = 0; var pollVotes = 0; var statusUpdates = 0; var withoutChat = 0; var unknownTypes: [Int: Int] = [:] }`
  - `final class WhatsAppReader` with `init(_ files: ExtractedDatabases) throws`, `func chats() throws -> [SourceChat]` (latest first), `func messages(in chats: Set<String>, each: (SourceMessage) throws -> Void) throws -> ReadSummary`
  - `Fixtures.makeChatDatabase(at: URL, ...)` with the spec's tables and an invented conversation

- [ ] **Step 1: Write the failing tests**

```swift
@Test func missingColumnStopsTheImport()   // drop ZWAMESSAGE.ZSTANZAID -> .unfamiliarDatabase(missing: ["ZWAMESSAGE.ZSTANZAID"])
@Test func missingTableStopsTheImport()    // no ZWAGROUPMEMBER -> its columns are listed as missing
@Test func appleDatesAreConverted()        // ZMESSAGEDATE 0 -> 2001-01-01T00:00:00Z
@Test func danishTextAndEmojiSurvive()     // "Rødkål på Ærø 🚲\nto linjer" unchanged
@Test func contactNameWins()               // contacts "Pedro Almeida", chat "Pedro", push name "PA" -> "Pedro Almeida"
@Test func numberIsTheLastResort()         // "4512345678@s.whatsapp.net", no name -> "+4512345678"
@Test func contactIDWithoutEnding()        // ZWHATSAPPID "4512345678" matches the JID
@Test func hiddenIDUsesTheContact()        // member "99@lid", contact ZLID "99@lid" -> the contact's name
@Test func hiddenIDWithoutContact()        // -> "Unknown member"
@Test func contactsWithoutHiddenIDColumn() // no ZLID column -> reads normally
@Test func groupMessageHasItsSender()      // isFromMe -> senderName nil, otherwise the member's name
@Test func captionIsTheTextOfAPhoto()      // type 1, ZTITLE "Label" -> kind .photo, text "Label"
@Test func deletedHasNoText()              // type 14 -> kind .deleted, text nil even when ZTEXT is set
@Test func unknownTypeIsKept()             // type 99 -> kind .unsupported, unknownTypes == [99: 1]
@Test func everyRowIsAccountedFor()        // read == delivered + pollVotes + statusUpdates + withoutChat
@Test func statusUpdatesAreNotAChat()      // "status@broadcast" not in chats()
@Test func missingMessageIDGetsAStableKey()// ZSTANZAID nil: same key on two reads, different for two different messages
```

- [ ] **Step 2: Run** `swift test --filter WhatsAppReaderTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Check the layout with `columns(of:)` before any other query. Types follow the spec's table. `key` is the stanza ID plus direction and sender JID; without a stanza ID it is a SHA-256 of date, direction, sender JID, type and text. A null date is 1970-01-01, so the row is kept. A group event whose `ZTEXT` is a JID, JSON or a code word gets text nil and is shown as "Group event". `read` counts the rows of the chosen chats plus those that belong to no chat or to the status chat, so the numbers add up for any selection. Messages are streamed, never collected in an array.
- [ ] **Step 4: Run** again. Expected: PASS, 17 tests.
- [ ] **Step 5: Commit.** `git commit -m "feat: read WhatsApp chats, messages and names"`

---

### Task 5: The archive

**Files:**
- Create: `Sources/ArchiveCore/ArchiveStore.swift`, `Sources/ArchiveCore/TextFolding.swift`, `Tests/ArchiveCoreTests/ArchiveStoreTests.swift`, `Tests/ArchiveCoreTests/TextFoldingTests.swift`

**Interfaces:**
- Consumes: `SQLiteDatabase`, `SourceChat`, `SourceMessage`, `WhatsAppVariant`
- Produces:
  - `enum TextFolding { static func fold(_ text: String) -> String; static func matches(of words: [String], in text: String) -> [Range<String.Index>] }`
  - `struct ArchivedPhone: Identifiable, Sendable { let id: Int64; let deviceID: String; let name: String; let variant: WhatsAppVariant; let lastImport: Date }`
  - `struct ArchivedChat: Identifiable, Sendable { let id: Int64; let phoneID: Int64; let jid: String; let name: String; let isGroup: Bool; let messageCount: Int; let lastMessageAt: Date? }`
  - `struct ArchivedMessage: Identifiable, Equatable, Sendable { let id: Int64; let chatID: Int64; let sentAt: Date; let isFromMe: Bool; let senderName: String?; let kind: MessageKind; let text: String? }`
  - `struct ImportCounts: Equatable, Sendable { var added = 0; var updated = 0; var unchanged = 0 }`
  - `actor ArchiveStore` with `init(folder: URL) throws`, `phones()`, `chats(phone: Int64?)`, `importedChats(deviceID: String, variant: WhatsAppVariant) -> Set<String>`, `messages(chat: Int64, around: Int64?, limit: Int) -> [ArchivedMessage]`, `messages(chat: Int64, before: Int64, limit: Int)`, `messages(chat: Int64, after: Int64, limit: Int)`, `deletePhone(_ id: Int64)`, and `importMessages(from: BackupInfo, variant: WhatsAppVariant, chats: [SourceChat], read: sending ((SourceMessage) throws -> Void) throws -> ReadSummary) throws -> (ImportCounts, ReadSummary)`

Tables: `phones` (unique device ID + variant), `chats` (unique phone + JID), `messages` (unique chat + key, index on chat + date + id), `message_text` (FTS5, `rowid` = message id, folded text). `PRAGMA user_version = 1`, `secure_delete = ON`, `foreign_keys = ON`, WAL.

- [ ] **Step 1: Write the failing tests**

```swift
// TextFolding
@Test func folds()                        // "Rødkål" -> "rodkal", "ÆRØ" -> "aero", "José" -> "jose", "STRASSE" -> "strasse"
@Test func rangesPointIntoTheOriginal()   // word "aer" in "På Ærø" -> the range covering "Ær"
@Test func noWordsNoRanges()              // [] -> []
// ArchiveStore
@Test func importThenBrowse()             // names, counts and order as imported
@Test func secondImportAddsOnlyNew()      // 3 messages, then the same 3 + 1 -> added 1, unchanged 3, 4 rows
@Test func editedMessageIsUpdated()       // same key, new text -> updated 1; the old word is no longer found
@Test func deletedMessageLosesItsText()   // same key now .deleted -> text nil, not found by search
@Test func goneFromPhoneStays()           // second import without message 1 -> message 1 still there
@Test func failureLeavesArchiveUntouched()// the reader throws after 2 messages -> chats and messages as before
@Test func samePersonOnTwoPhones()        // two phones, same JID -> two chats
@Test func deletePhoneRemovesEverything() // its chats, messages and index rows gone, the other phone intact, and the database files no longer contain the deleted text's bytes
@Test func aroundCentresOnAMessage()      // 100 messages, around #50, limit 20 -> contains #50, in order
@Test func sameSecondKeepsOrder()         // two messages with one timestamp: stable order, neither lost when paging
@Test func excludedFromTimeMachine()      // the folder's isExcludedFromBackup is true
```

- [ ] **Step 2: Run** `swift test --filter "ArchiveStoreTests|TextFoldingTests"`. Expected: FAIL.
- [ ] **Step 3: Implement `TextFolding`.** Fold one `Character` at a time (æ to ae, ø to o, then case and diacritic folding with a fixed locale) and keep the index of the original character for every folded one, so ranges can be mapped back.
- [ ] **Step 4: Implement `ArchiveStore`.** One transaction per import. Paging uses (date, id), never an offset. After `deletePhone`: rebuild the FTS index, `VACUUM`, `wal_checkpoint(TRUNCATE)`. A `user_version` above 1 is refused, not opened.
- [ ] **Step 5: Run** again. Expected: PASS, 14 tests.
- [ ] **Step 6: Commit.** `git commit -m "feat: local archive with repeatable imports"`

---

### Task 6: Search

**Files:**
- Create: `Sources/ArchiveCore/SearchQuery.swift`, `Tests/ArchiveCoreTests/SearchTests.swift`
- Modify: `Sources/ArchiveCore/ArchiveStore.swift`

**Interfaces:**
- Consumes: `ArchiveStore`, `TextFolding`
- Produces:
  - `struct SearchFilter: Equatable, Sendable { var phoneID: Int64?; var chatID: Int64?; var from: Date?; var to: Date? }` (`to` is exclusive)
  - `struct SearchQuery: Equatable, Sendable { init?(_ text: String); let words: [String] }`, folded words, nil when there is nothing to search for
  - `struct ChatHits: Identifiable, Sendable { let chat: ArchivedChat; let count: Int; let latest: ArchivedMessage; var id: Int64 { chat.id } }`
  - `extension ArchiveStore { func search(_ query: SearchQuery, filter: SearchFilter) throws -> [ChatHits]; func hits(_ query: SearchQuery, filter: SearchFilter, chat: Int64, before: Int64?, limit: Int) throws -> [ArchivedMessage] }`

- [ ] **Step 1: Write the failing tests**

```swift
@Test func allWordsInAnyOrder()       // "april lighthouse" finds "2 tickets lighthouse in April", not "lighthouse in May"
@Test func lastWordMatchesTheStart()  // "light" finds "lighthouse"; "light april" does not
@Test func accentsBothWays()          // "rodkal" finds "rødkål" and "rødkål" finds "rodkal"
@Test func specialCharactersAreSafe() // "\"", "a*", "-", "NOT", "a AND b", "(", "price:" : no error
@Test func operatorsAreWords()        // "not" finds "not today"
@Test func punctuationOnlyIsNoQuery() // SearchQuery("  ?! ") == nil
@Test func numbersAndPrices()         // "2400" finds "EUR 2400/week"
@Test func scriptsWithoutSpaces()     // "灯塔" finds "我们要去灯塔吗"
@Test func countsAreComplete()        // 700 hits in one chat -> count == 700
@Test func newestChatFirst()          // ordered by latest hit
@Test func filtersCombine()           // phone + chat + dates; a message exactly at `to` is left out
@Test func fastOnAHalfMillion()       // 500,000 invented messages, search under 300 ms; runs only when PERF=1
```

- [ ] **Step 2: Run** `swift test --filter SearchTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Split on anything that is not a letter or digit, after folding. Build the FTS5 expression from quoted words, the last with `*`, and bind it. When a word contains Han, Hiragana, Katakana, Hangul, Thai, Lao, Khmer or Myanmar letters, use `LIKE '%' || ? || '%' ESCAPE '\'` on the folded text for the whole query instead.
- [ ] **Step 4: Run** `swift test --filter SearchTests`, then `PERF=1 swift test -c release --filter fastOnAHalfMillion`. Expected: PASS both.
- [ ] **Step 5: Commit.** `git commit -m "feat: search all chats"`

---

### Task 7: The steps and the import run

**Files:**
- Create: `Sources/ArchiveCore/ImportSteps.swift`, `Sources/ArchiveCore/ImportService.swift`, `Sources/ArchiveCore/DiagnosticReport.swift`, `Tests/ArchiveCoreTests/ImportStepsTests.swift`, `Tests/ArchiveCoreTests/ImportServiceTests.swift`

**Interfaces:**
- Consumes: everything above
- Produces:
  - `enum ImportStep: Int, CaseIterable, Sendable { case connect, prepare, backUp, chooseChats, putBack }`
  - `struct ConnectedPhone: Equatable, Sendable { let usbSerial: String }`
  - `struct ImportSteps: Equatable, Sendable` with `current: ImportStep`, `problem: ImportError?`, `chosenBackup: BackupInfo?`, `encryptionWarning: Bool`, and `mutating` functions `phoneChanged(_ phone: ConnectedPhone?)`, `confirmPrepared(now: Date)`, `backupsChanged(_ backups: [BackupInfo])`, `useExisting(_ backup: BackupInfo)`, `failed(_ error: ImportError)`, `imported()`, `startOver()`
  - `struct PreparedImport: Sendable { let backup: BackupInfo; let sources: [(variant: WhatsAppVariant, chats: [SourceChat], alreadyImported: Set<String>)] }`
  - `actor ImportService` with `init(store: ArchiveStore, workFolder: URL)`, `prepare(_ backup: BackupInfo) async throws -> PreparedImport`, `run(_ prepared: PreparedImport, chosen: [WhatsAppVariant: Set<String>], progress: @Sendable (Int, Int) -> Void) async throws -> ImportResult`, `discard()`, `static func sweep(_ workFolder: URL)`
  - `struct ImportResult: Equatable, Sendable { let counts: ImportCounts; let summary: ReadSummary }`
  - `struct DiagnosticReport { init(error: ImportError, iosVersion: String?, summary: ReadSummary?); var text: String }`

- [ ] **Step 1: Write the failing tests**

```swift
// ImportSteps
@Test func oldBackupDoesNotCount()        // finished before confirmPrepared -> still on .backUp
@Test func newBackupMovesOn()             // finished after it -> .chooseChats with that backup
@Test func runningBackupKeepsWaiting()    // finishedAt nil -> still on .backUp, no problem shown
@Test func otherPhonesBackupIsIgnored()   // another device ID, a phone connected -> still on .backUp
@Test func unpluggingDuringBackupWaits()  // phoneChanged(nil) on .backUp -> stays, nothing lost
@Test func unpluggingAfterBackupIsFine()  // on .chooseChats -> stays
@Test func encryptedBackupIsNamed()       // new but encrypted -> problem .backupEncrypted, still on .backUp
@Test func earlierEncryptedBackupWarns()  // encryptionWarning == true before a new backup is made
@Test func missingChatsGoBackToPrepare()  // failed(.chatsMissing) -> current .prepare, problem kept
@Test func existingBackupCanBeUsed()      // useExisting -> .chooseChats without a phone
// ImportService
@Test func endToEnd()                     // invented backup -> prepare -> run -> found by search
@Test func onlyChosenChatsAreImported()   // the text of a chat not chosen is in no file of the archive folder
@Test func earlierChoicesAreRemembered()  // second prepare -> alreadyImported holds the first choice
@Test func workFolderIsEmptyAfterSuccess()
@Test func workFolderIsEmptyAfterFailure()
@Test func cancelStopsAndChangesNothing() // Task cancelled mid-run -> archive as before, work folder empty
@Test func reportHoldsNoPrivateData()     // a report made from a backup with name, number and text contains none of them
```

- [ ] **Step 2: Run** `swift test --filter "ImportStepsTests|ImportServiceTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.** `ImportSteps` has no clock, timer or file access: everything comes in as arguments. The work folder lives from `prepare` until `run` ends, `discard()` or an error. `run` checks for cancellation every 1,000 messages. `DiagnosticReport` takes only the arguments shown, so nothing private can reach it.
- [ ] **Step 4: Run** `swift test`. Expected: PASS, whole suite.
- [ ] **Step 5: Commit.** `git commit -m "feat: guided import from backup to archive"`

---

### Task 8: The import screens

Before writing views, invoke `unslop:unslop`. The direction is already decided in the spec, so do not ask for a new one.

**Files:**
- Create: `Sources/ChatArchive/Theme.swift`, `LockView.swift`, `PhoneWatcher.swift`, `ImportModel.swift`, and in `Import/`: `ImportView.swift`, `ConnectStep.swift`, `PrepareStep.swift`, `BackUpStep.swift`, `ChooseChatsStep.swift`, `PutBackStep.swift`
- Modify: `Sources/ChatArchive/ChatArchiveApp.swift` (replaces the temporary window)

**Interfaces:**
- Consumes: `ImportSteps`, `ImportService`, `BackupLocator`, `BackupFolderAccess`, `DiagnosticReport`
- Produces: `Theme` (the spec's colours, sizes and spacing; no view holds a raw value), `@MainActor @Observable final class ImportModel`, `ImportView`

- [ ] **Step 1: `Theme`.** The spec's tokens as light and dark colours.
- [ ] **Step 2: `LockView`.** `LAContext` with `.deviceOwnerAuthentication`. The archive is not opened before it succeeds. After a refusal: "Unlock to see your chats" and an Unlock button. On a Mac with no password it says one is needed.
- [ ] **Step 3: `PhoneWatcher`.** IOKit notifications for `IOUSBHostDevice` with vendor 0x05AC and a product name of "iPhone"; reports `ConnectedPhone` from the USB serial number. This needs no USB entitlement: listing devices worked in the sandbox test. Nothing is opened or sent to the phone.
- [ ] **Step 4: The five steps** as in the spec's sketch: finished steps collapse to one line, only the current one is open. In Back up, look for backups every 3 seconds and only while that step shows. "Open Finder" uses `NSWorkspace`. If the phone is not recognised, "Continue without detection" moves on.
- [ ] **Step 5: Choose chats.** Search field, Select all, Select none, a row per chat with name, message count and last date. Nothing is ticked on a first import; earlier choices are ticked on a repeat. Import is disabled with nothing ticked.
- [ ] **Step 6: Result.** "{n} messages imported", "{n} left out" with the reasons, and a line when there were unknown types. A problem shows the spec's words and Copy error report.
- [ ] **Step 7: Demo data.** `--demo` starts the app on invented data in a temporary folder with no real access, so every screen, each problem included, can be seen and photographed without a phone. It shows "Demo data" in the title.
- [ ] **Step 8: Check.** Run `scripts/build-app.sh`, open it with `--demo`, and look at every step in light and dark, at the smallest window size (900 x 600), with VoiceOver labels and full keyboard use. Go through the unslop checklist.
- [ ] **Step 9: Commit.** `git commit -m "feat: guided import screens"`

---

### Task 9: The search screens

**Files:**
- Create: `Sources/ChatArchive/SearchModel.swift`, and in `Search/`: `SearchView.swift`, `ChatSidebar.swift`, `ConversationView.swift`, `MessageRow.swift`, `FilterBar.swift`, `PhonesView.swift`
- Modify: `Sources/ChatArchive/ChatArchiveApp.swift`

**Interfaces:**
- Consumes: `ArchiveStore`, `SearchQuery`, `SearchFilter`, `ChatHits`, `TextFolding.matches`, `Theme`
- Produces: the app's main window. With an empty archive it opens on `ImportView`, otherwise on search.

- [ ] **Step 1: `SearchModel`.** Searches 150 ms after typing stops and drops the answer to an older query. With no query the sidebar lists all chats, latest first.
- [ ] **Step 2: Sidebar.** Name and count per chat, "{n} in {m} chats" above. Up and Down move, Return opens. With no hits: "No messages found" and, when a filter is on, Clear filters.
- [ ] **Step 3: Conversation.** Date stamp column, name, text. It opens at the hit and loads 100 more in each direction on scrolling, keeping the place. Hits carry the highlighter; Previous and Next (Shift-Command-G, Command-G) go through them. Text can be selected and copied.
- [ ] **Step 4: Filters.** Phone (only with more than one), chat, from and to date. The chosen "to" day is included, so pass the start of the next day.
- [ ] **Step 5: Kinds without text** show their name in secondary colour: Photo, Video, Voice message, Contact, Location, Group event, Link, Document, GIF, Message deleted, Sticker, Poll, Unsupported message. A caption follows on the same line.
- [ ] **Step 6: Phones.** A list with last import, Import again, and Delete history. The confirmation names the phone and says "{n} messages are deleted from this Mac. The phone is not changed".
- [ ] **Step 7: Keyboard.** Command-F focuses the search field, Escape clears it.
- [ ] **Step 8: Check** with `--demo`: light and dark, 900 x 600, a 5,000-character message, a chat with 50,000 messages scrolling smoothly, right-to-left text, VoiceOver. Then the unslop checklist, including its template check.
- [ ] **Step 9: Commit.** `git commit -m "feat: search and read chats"`

---

### Task 10: First real phone

The owner does this. Claude sees counts, yes or no answers, and error reports only.

**Files:**
- Create: `README.md` (build, use, where the data is, how to delete everything)

- [ ] **Step 1: Write the README.** The data is in `~/Library/Containers/local.chat-archive/`.
- [ ] **Step 2: Hand over** `dist/Chat Archive.app` with this list for the owner's own phone:
  1. Turn Wi-Fi off on the Mac, then go through all five steps.
  2. Compare one long chat, one group and one client: oldest and newest message, times, senders, æ ø å and emojis.
  3. Check that a photo, video, voice message, document, location, contact and GIF each show the right word. These type numbers are unconfirmed (see the spec).
  4. Report the imported and left-out counts and any "Unsupported message" type numbers.
  5. Import the same backup again. Expected: 0 added.
  6. Quit, then send the phone a message, back up and import. Expected: the new message is found.
- [ ] **Step 3: Fix what comes back,** each with a failing test on invented data first.
- [ ] **Step 4: Final check.** Run: `swift test && scripts/build-app.sh`. Expected: all pass, `network: blocked`.
- [ ] **Step 5: Commit.** `git commit -m "docs: how to use Chat Archive"`
