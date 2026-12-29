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
}

public enum MessageKind: String, Sendable {
    case text, photo, video, voice, contact, location, groupEvent, link, document, gif, deleted, sticker, poll
    case system, unsupported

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
}

/// `read` is always the sum of `delivered` and the three reasons for leaving a row out.
public struct ReadSummary: Equatable, Sendable {
    public var read = 0
    public var delivered = 0
    public var pollVotes = 0
    public var statusUpdates = 0
    public var withoutChat = 0
    /// WhatsApp's type number and how many messages had it. These are delivered as `.unsupported`.
    public var unknownTypes: [Int: Int] = [:]

    public init() {}

    static func += (total: inout ReadSummary, other: ReadSummary) {
        total.read += other.read
        total.delivered += other.delivered
        total.pollVotes += other.pollVotes
        total.statusUpdates += other.statusUpdates
        total.withoutChat += other.withoutChat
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
}

public struct ImportCounts: Equatable, Sendable {
    public var added = 0
    public var updated = 0
    public var unchanged = 0
    /// Messages whose photo or other file is not in the backup.
    public var filesMissing = 0

    public init(added: Int = 0, updated: Int = 0, unchanged: Int = 0, filesMissing: Int = 0) {
        self.added = added
        self.updated = updated
        self.unchanged = unchanged
        self.filesMissing = filesMissing
    }
}
