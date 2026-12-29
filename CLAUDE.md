# Chat Archive

A fully local Mac app that imports WhatsApp chats from an iPhone backup and searches them.

Spec: [docs/superpowers/specs/2026-12-29-chat-archive-design.md](docs/superpowers/specs/2026-12-29-chat-archive-design.md)

## Commands

- `swift build`
- `swift test`
- `scripts/build-app.sh` builds, signs and checks `dist/Chat Archive.app`
- `scripts/build-windows.sh` tests the Windows version in `windows/` and makes `dist/Chat Archive.exe`. Its rules are in [its spec](docs/superpowers/specs/2026-12-29-chat-archive-windows-design.md)

## Rules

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
