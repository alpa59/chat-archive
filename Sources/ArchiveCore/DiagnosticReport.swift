import Foundation

/// What the owner can copy and send. It is built from codes, counts and versions only.
public struct DiagnosticReport: Sendable {
    public let text: String

    public init(error: ImportError, iosVersion: String?, summary: ReadSummary?) {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "Chat Archive error report",
            "Error: \(Self.name(error))",
            "macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "iOS: \(iosVersion ?? "unknown")",
        ]
        if let summary {
            lines.append("Read: \(summary.read), imported: \(summary.delivered), poll votes: \(summary.pollVotes), "
                + "status updates: \(summary.statusUpdates), without chat: \(summary.withoutChat), "
                + "calls without chat: \(summary.callsWithoutChat)")
            lines.append(Extra.allCases.map { "\($0.rawValue): \(summary.found[$0] ?? 0)" }.joined(separator: ", "))
            for (type, count) in summary.unknownTypes.sorted(by: { $0.key < $1.key }) {
                lines.append("Unknown type \(type): \(count)")
            }
        }
        text = lines.joined(separator: "\n")
    }

    private static func name(_ error: ImportError) -> String {
        switch error {
        case .backupUnfinished: "backup unfinished"
        case .backupEncrypted: "backup encrypted"
        case .wrongPassword: "wrong backup password"
        case .chatsMissing: "chats missing"
        case .whatsAppNotFound: "WhatsApp not found"
        case .unfamiliarDatabase(let missing): "unfamiliar database, missing \(missing.joined(separator: ", "))"
        case .notEnoughSpace(let bytes): "not enough space, \(bytes) bytes needed"
        case .unreadable(let code): "unreadable, code \(code)"
        }
    }
}
