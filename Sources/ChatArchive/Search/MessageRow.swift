import ArchiveCore
import SwiftUI

/// One line in the record: date stamp, name, text.
struct MessageRow: View {
    let message: ArchivedMessage
    let words: [String]
    let isCurrentHit: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
            Text(verbatim: Stamp.full(message.sentAt))
                .font(Theme.stamp)
                .foregroundStyle(isCurrentHit ? Theme.text : Theme.muted)
                .frame(width: Theme.Size.stampColumn, alignment: .leading)
            Text(verbatim: message.isFromMe ? "You" : message.senderName ?? "")
                .font(Theme.bodyMedium)
                .foregroundStyle(message.isFromMe ? Theme.secondary : Theme.text)
                .lineLimit(1)
                .frame(width: Theme.Size.nameColumn, alignment: .leading)
                .help(Text(verbatim: message.senderName ?? ""))
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                words(of: message)
                    .font(Theme.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if message.media != nil { MediaView(message: message) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.tight)
        .background(isCurrentHit ? Theme.raised : .clear)
        .accessibilityElement(children: message.media == nil ? .combine : .contain)
    }

    private func words(of message: ArchivedMessage) -> Text {
        guard let text = message.text else {
            let title = message.kind == .unsupported && message.media != nil ? "File" : message.kind.title
            return Text(verbatim: title).foregroundStyle(Theme.secondary)
        }
        let body = Text(marked(text)).foregroundStyle(Theme.text)
        if [.text, .link, .unsupported].contains(message.kind) { return body }
        return Text("\(Text(verbatim: message.kind.title).foregroundStyle(Theme.secondary))  \(body)")
    }

    /// Built from a plain string, so nothing in a message is read as Markdown or becomes a link.
    private func marked(_ text: String) -> AttributedString {
        var marked = AttributedString(text)
        for range in TextFolding.matches(of: words, in: text) {
            guard let lower = AttributedString.Index(range.lowerBound, within: marked),
                  let upper = AttributedString.Index(range.upperBound, within: marked) else { continue }
            marked[lower..<upper].backgroundColor = Theme.highlighter
        }
        return marked
    }
}

extension MessageKind {
    var title: String {
        switch self {
        case .text: "Empty message"
        case .photo: "Photo"
        case .video: "Video"
        case .voice: "Voice message"
        case .contact: "Contact"
        case .location: "Location"
        case .groupEvent: "Group event"
        case .link: "Link"
        case .document: "Document"
        case .gif: "GIF"
        case .deleted: "Message deleted"
        case .sticker: "Sticker"
        case .poll: "Poll"
        case .system: "System message"
        case .unsupported: "Unsupported message"
        }
    }
}
