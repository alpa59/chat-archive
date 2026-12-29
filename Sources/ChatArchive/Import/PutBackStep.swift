import ArchiveCore
import SwiftUI

struct PutBackStep: View {
    let model: ImportModel
    var close: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            if let result = model.result { ResultView(result: result) }
            Instructions(lines: [
                "In WhatsApp > Settings > Chats > Chat backup, turn on End-to-end encrypted backup",
                "Set Auto Backup back to what it was",
                "In Finder, select \(model.phoneName) and set its backup back to iCloud if it was",
                "To remove the backup from this Mac, click Manage Backups in Finder and delete it. "
                    + "Photos and other files can then no longer be shown",
            ])
            Note("Keep this order, so WhatsApp never uploads your chats without its own protection")
            HStack(spacing: Theme.Space.small) {
                Button("Import again", action: model.startOver)
                if let close { Button("Search your chats", action: close).primaryButton() }
            }
        }
    }
}

struct ResultView: View {
    let result: ImportResult

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Text(verbatim: "\(messages(result.summary.delivered)) imported")
                .font(Theme.bodyMedium)
                .foregroundStyle(Theme.text)
            line("\(result.counts.added.formatted()) new, \(result.counts.updated.formatted()) changed, "
                + "\(result.counts.unchanged.formatted()) already here")
            line("\(leftOut.formatted()) left out\(reasons)")
            if result.counts.filesMissing > 0 {
                line("Photos and other files not in the backup: \(result.counts.filesMissing.formatted())")
            }
            line("Found: " + (Extra.allCases.map { ($0.rawValue, result.summary.found[$0] ?? 0) }
                + [("Group members", result.counts.members)])
                .map { "\($0.0.lowercased()) \($0.1.formatted())" }.joined(separator: ", "))
            if result.summary.callsWithoutChat > 0 {
                line("Calls with someone who has no chat here: \(result.summary.callsWithoutChat.formatted())")
            }
            if !result.summary.unknownTypes.isEmpty {
                line("\(messages(result.summary.unknownTypes.values.reduce(0, +))) of a type this app does not know, "
                    + "kept with their text (\(types))")
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text).font(Theme.body).foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func messages(_ count: Int) -> String { count == 1 ? "1 message" : "\(count.formatted()) messages" }

    private var leftOut: Int {
        result.summary.pollVotes + result.summary.statusUpdates + result.summary.withoutChat
    }

    private var reasons: String {
        let parts = [
            (result.summary.pollVotes, "poll vote", "poll votes"),
            (result.summary.statusUpdates, "status update", "status updates"),
            (result.summary.withoutChat, "message without a chat", "messages without a chat"),
        ].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
    }

    private var types: String {
        result.summary.unknownTypes.sorted { $0.key < $1.key }
            .map { "type \($0.key): \($0.value.formatted())" }.joined(separator: ", ")
    }
}
