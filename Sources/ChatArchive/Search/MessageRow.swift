import ArchiveCore
import SwiftUI

/// One line in the record: date stamp, name, text.
struct MessageRow: View {
    let message: ArchivedMessage
    let words: [String]
    let isMarked: Bool
    let jump: (LinkedMessage) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
            Text(verbatim: Stamp.full(message.sentAt))
                .font(Theme.stamp)
                .foregroundStyle(isMarked ? Theme.text : Theme.muted)
                .frame(width: Theme.Size.stampColumn, alignment: .leading)
            Text(verbatim: message.isFromMe ? "You" : message.senderName ?? "")
                .font(Theme.bodyMedium)
                .foregroundStyle(message.isFromMe ? Theme.secondary : Theme.text)
                .lineLimit(1)
                .frame(width: Theme.Size.nameColumn, alignment: .leading)
                .help(Text(verbatim: message.senderName ?? ""))
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                if !marks.isEmpty { Text(verbatim: marks).font(Theme.meta).foregroundStyle(Theme.secondary) }
                if message.isReply { original }
                words(of: message)
                    .font(Theme.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if message.media != nil { MediaView(message: message) }
                if let reactions = message.reactions {
                    Text(verbatim: reactions).font(Theme.meta).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Reactions: \(reactions)")
                }
                ForEach(message.answers) { answer in
                    link("Answered by \(answer.sender), \(Stamp.full(answer.sentAt))", to: answer)
                        .help("Show the answer")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.tight)
        .background(isMarked ? Theme.raised : .clear)
        .accessibilityElement(children: message.media == nil && message.original == nil && message.answers.isEmpty ? .combine : .contain)
    }

    private var marks: String {
        [(message.isForwarded, "Forwarded"), (message.isEdited, "Edited"), (message.isStarred, "Starred")]
            .filter(\.0).map(\.1).joined(separator: " · ")
    }

    /// What this message answers, in one line.
    private var original: some View {
        HStack(spacing: Theme.Space.small) {
            Theme.muted.frame(width: Theme.Size.quoteBar)
            if let original = message.original {
                link("\(original.sender): \(original.line)", to: original).help("Show the message this answers")
            } else {
                Text(verbatim: "Answers a message that is not here").font(Theme.meta).foregroundStyle(Theme.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func link(_ text: String, to other: LinkedMessage) -> some View {
        Button { jump(other) } label: {
            Text(verbatim: text).font(Theme.meta).foregroundStyle(Theme.secondary).lineLimit(1).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    private func words(of message: ArchivedMessage) -> Text {
        guard let text = message.text else {
            let title = message.kind == .unsupported && message.media != nil ? "File" : message.kind.title
            return Text(verbatim: title).foregroundStyle(Theme.secondary)
        }
        let body = Text(marked(text)).foregroundStyle(Theme.text)
        if message.kind.speaksForItself { return body }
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

extension LinkedMessage {
    var sender: String { isFromMe ? "You" : senderName ?? "Unknown member" }

    /// The start of the text, or what it is when it has none.
    var line: String {
        guard let text else { return kind.title }
        let start = text.prefix(200).split(whereSeparator: \.isNewline).joined(separator: " ")
        return kind.speaksForItself ? start : "\(kind.title)  \(start)"
    }
}

extension MessageKind {
    /// The text is enough without the kind before it.
    var speaksForItself: Bool { [.text, .link, .call].contains(self) }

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
        case .call: "Call"
        case .unsupported: "Unsupported message"
        }
    }
}
