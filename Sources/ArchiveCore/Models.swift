// Value types shared by the readers, the archive and the app.
import Foundation

public enum WhatsAppVariant: String, CaseIterable, Sendable {
    case personal, business

    public var domain: String {
        switch self {
        case .personal: "AppDomainGroup-group.net.whatsapp.WhatsApp.shared"
        case .business: "AppDomainGroup-group.net.whatsapp.WhatsAppSMB.shared"
        }
    }
}

/// Carries codes, table and column names and sizes only, never anything from a chat or a path.
public enum ImportError: Error, Equatable, Sendable {
    case backupUnfinished
    /// A password is needed.
    case backupEncrypted
    case wrongPassword
    case chatsMissing
    case whatsAppNotFound
    case unfamiliarDatabase(missing: [String])
    case notEnoughSpace(neededBytes: Int64)
    case unreadable(code: Int32)
}

public struct SourceChat: Equatable, Sendable {
    public let jid: String
    public let name: String
    public let isGroup: Bool
    public let messageCount: Int
    public let lastMessageAt: Date?
    /// Empty when it is not a group.
    var members: [SourceMember] = []
}

public struct SourceMember: Equatable, Sendable {
    /// The one with the phone number, when the contacts tell which number belongs to a hidden ID.
    let jid: String
    let name: String
}

public enum MessageKind: String, Sendable {
    case text, photo, video, voice, contact, location, groupEvent, link, document, gif, deleted, sticker, poll
    case system, unsupported, call

    var hasFile: Bool { [.photo, .video, .voice, .document, .gif, .sticker].contains(self) }
}

public struct SourceMessage: Equatable, Sendable {
    /// The same message has the same key in every backup.
    public let key: String
    public let chatJID: String
    public let sentAt: Date
    public let isFromMe: Bool
    public let senderName: String?
    public let kind: MessageKind
    public let text: String?
    /// The file's path on the phone.
    var mediaPath: String?
    /// WhatsApp's ID of the message this one answers.
    var replyTo: String?
    var isForwarded = false
    var isEdited = false
    var isStarred = false
    /// Ready to show, "❤️ Pedro, 👍 You".
    var reactions: String?
}

/// What was recognised in the messages. The result shows each with its count, because the owner's phone is the only real test.
public enum Extra: String, CaseIterable, Sendable {
    case replies = "Replies", forwarded = "Forwarded", reactions = "Reactions", polls = "Polls", calls = "Calls"
    case contacts = "Contacts", places = "Places", edited = "Edited", starred = "Starred", business = "Business"
}

/// `read` is always the sum of `delivered` and the three reasons for leaving a row out.
/// A call that only the phone's call list has counts as a row.
public struct ReadSummary: Equatable, Sendable {
    public var read = 0
    public var delivered = 0
    public var pollVotes = 0
    public var statusUpdates = 0
    public var withoutChat = 0
    public var found: [Extra: Int] = [:]
    /// Calls with someone who has no chat on the phone.
    public var callsWithoutChat = 0
    /// WhatsApp's type number and how many messages had it. These are delivered as `.unsupported`.
    public var unknownTypes: [Int: Int] = [:]

    public init() {}

    static func += (total: inout ReadSummary, other: ReadSummary) {
        total.read += other.read
        total.delivered += other.delivered
        total.pollVotes += other.pollVotes
        total.statusUpdates += other.statusUpdates
        total.withoutChat += other.withoutChat
        total.found.merge(other.found, uniquingKeysWith: +)
        total.callsWithoutChat += other.callsWithoutChat
        total.unknownTypes.merge(other.unknownTypes, uniquingKeysWith: +)
    }
}

/// The chosen chats of one WhatsApp app on a phone.
public struct ImportSource: Sendable {
    public let variant: WhatsAppVariant
    public let chats: [SourceChat]
    var files: BackupFiles?
}

public struct ArchivedPhone: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let deviceID: String
    public let name: String
    public let variant: WhatsAppVariant
    public let lastImport: Date
}

public struct ArchivedChat: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let phoneID: Int64
    public let jid: String
    public let name: String
    public let isGroup: Bool
    public let messageCount: Int
    public let lastMessageAt: Date?

    /// Nil for groups and hidden IDs.
    public var phoneNumber: String? { WhatsAppReader.phoneNumber(of: jid) }
}

public struct ArchivedMessage: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let chatID: Int64
    public let sentAt: Date
    public let isFromMe: Bool
    public let senderName: String?
    public let kind: MessageKind
    public let text: String?
    public var media: MediaFile?
    /// WhatsApp's ID of the message this one answers.
    var replyTo: String?
    public var isForwarded = false
    public var isEdited = false
    public var isStarred = false
    public var reactions: String?
    /// The message this one answers, when it is in the archive.
    public var original: LinkedMessage?
    /// Oldest first.
    public var answers: [LinkedMessage] = []

    public var isReply: Bool { replyTo != nil }
}

/// The other end of a reply.
public struct LinkedMessage: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let sentAt: Date
    public let isFromMe: Bool
    public let senderName: String?
    public let kind: MessageKind
    public let text: String?

    init(_ message: ArchivedMessage) {
        id = message.id
        sentAt = message.sentAt
        isFromMe = message.isFromMe
        senderName = message.senderName
        kind = message.kind
        text = message.text
    }
}

public struct ArchivedMember: Identifiable, Equatable, Sendable {
    let jid: String
    public let name: String
    public var id: String { jid }
    /// Nil for hidden IDs.
    public var phoneNumber: String? { WhatsAppReader.phoneNumber(of: jid) }
}

public struct ImportCounts: Equatable, Sendable {
    public var added = 0
    public var updated = 0
    public var unchanged = 0
    /// Messages whose photo or other file is not in the backup.
    public var filesMissing = 0
    public var members = 0

    public init(added: Int = 0, updated: Int = 0, unchanged: Int = 0, filesMissing: Int = 0) {
        self.added = added
        self.updated = updated
        self.unchanged = unchanged
        self.filesMissing = filesMissing
    }
}
