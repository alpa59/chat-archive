import Foundation

/// A protobuf message without its description. Reading stops at anything it cannot follow.
struct Protobuf {
    private enum Value {
        case number(UInt64), bytes(ArraySlice<UInt8>)
    }

    private var fields: [(number: UInt64, value: Value)] = []

    init(_ data: Data?) { self.init([UInt8](data ?? Data())[...]) }

    private init(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        func number() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard let byte = rest.popFirst() else { return nil }
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return value }
            }
            return nil
        }
        while let tag = number() {
            switch tag & 7 {
            case 0:
                guard let value = number() else { return }
                fields.append((tag >> 3, .number(value)))
            case 1: rest = rest.dropFirst(8)
            case 2:
                guard let length = number(), length <= UInt64(rest.count) else { return }
                fields.append((tag >> 3, .bytes(rest.prefix(Int(length)))))
                rest = rest.dropFirst(Int(length))
            case 5: rest = rest.dropFirst(4)
            default: return
            }
        }
    }

    func numbers(_ field: UInt64) -> [UInt64] {
        fields.compactMap { if $0.number == field, case .number(let value) = $0.value { value } else { nil } }
    }

    func messages(_ field: UInt64) -> [Protobuf] { bytes(field).map(Protobuf.init) }

    /// Without empty ones.
    func texts(_ field: UInt64) -> [String] {
        bytes(field).compactMap { String(bytes: $0, encoding: .utf8) }.filter { !$0.isEmpty }
    }

    func has(_ field: UInt64) -> Bool { !bytes(field).isEmpty }

    private func bytes(_ field: UInt64) -> [ArraySlice<UInt8>] {
        fields.compactMap { if $0.number == field, case .bytes(let value) = $0.value { value } else { nil } }
    }
}

/// What WhatsApp packs into single columns. The field numbers are undocumented, see the spec.
enum WhatsAppFormats {
    /// From ZMETADATA.
    static func link(_ metadata: Data?) -> (replyTo: String?, isForwarded: Bool) {
        let metadata = Protobuf(metadata)
        return (metadata.texts(5).last, metadata.numbers(17).last ?? 0 > 0)
    }

    /// The text and buttons of an automatic message from a company, from ZMETADATA.
    static func template(_ metadata: Data?) -> String? {
        guard let template = Protobuf(metadata).messages(24).lazy.compactMap({ $0.messages(1).first }).first,
              let body = template.texts(6).first else { return nil }
        let buttons = template.messages(8).flatMap { $0.messages(1) + $0.messages(2) }.compactMap { button in
            button.texts(1).first.map { "[\($0)]" }
        }
        let links = template.messages(8).flatMap { $0.messages(2) }.compactMap { $0.texts(2).first }
        return ([body] + buttons + links).joined(separator: "\n")
    }

    /// "❤️ Pedro, 👍 You", oldest first, from ZRECEIPTINFO. A channel has counts and no names.
    static func reactions(_ receipt: Protobuf, name: (String) -> String) -> String? {
        var found: [(time: UInt64, text: String)] = []
        for group in receipt.messages(7) {
            for entry in group.messages(1) {
                guard let emoji = entry.texts(3).first else { continue }
                found.append((entry.numbers(4).first ?? 0, "\(emoji) \(entry.texts(2).first.map(name) ?? "Unknown member")"))
            }
            // Without a JID it is the phone's owner.
            for entry in group.messages(2) {
                guard let emoji = entry.texts(2).first else { continue }
                found.append((entry.numbers(3).first ?? 0, "\(emoji) You"))
            }
            for entry in group.messages(3).flatMap({ $0.messages(1) }) {
                guard let emoji = entry.texts(1).first, let count = entry.numbers(2).first else { continue }
                found.append((.max, "\(emoji) \(count)"))
            }
        }
        if found.isEmpty { return nil }
        return found.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element.text).joined(separator: ", ")
    }

    /// The question and a line for each option with who chose it, from ZRECEIPTINFO.
    static func poll(_ receipt: Protobuf, name: (String) -> String) -> String? {
        guard let poll = receipt.messages(8).first, let question = poll.texts(2).first else { return nil }
        let votes = poll.messages(5).map { (voter: $0.texts(4).first.map(name) ?? "Unknown member", options: $0.numbers(1)) }
            + poll.messages(6).map { (voter: "You", options: $0.numbers(1)) }
        let options = poll.messages(3).enumerated().map { index, option in
            let voters = votes.filter { $0.options.contains(UInt64(index)) }.map(\.voter)
            return "• \(option.texts(1).first ?? "")" + (voters.isEmpty ? "" : ": \(voters.joined(separator: ", "))")
        }
        return ([question] + options).joined(separator: "\n")
    }

    /// ZPUSHNAME of a message holds base64 and not a name.
    static func isEdited(_ info: String?) -> Bool {
        Protobuf(info.flatMap { Data(base64Encoded: $0) }).has(7)
    }

    /// A line for each card with the name, phone numbers and email addresses.
    static func contacts(names: String?, cards: String?) -> String? {
        let names = (names ?? "").components(separatedBy: "_$!<Name-Separator>!$_").filter { !$0.isEmpty }
        let lines = (cards ?? "").components(separatedBy: "_$!<VCard-Separator>!$_").compactMap(contact)
        let found = lines.isEmpty ? names : lines
        return found.isEmpty ? nil : found.joined(separator: "\n")
    }

    private static func contact(_ card: String) -> String? {
        var name: String?
        var details: [String] = []
        let unfolded = card.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "")
        for line in unfolded.components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            // "item1.TEL;type=CELL" is a TEL.
            let property = line[..<colon].prefix { $0 != ";" }.split(separator: ".").last?.uppercased()
            let value = line[line.index(after: colon)...].replacingOccurrences(of: "\\", with: "")
                .trimmingCharacters(in: .whitespaces)
            if value.isEmpty { continue }
            switch property {
            case "FN": name = value
            case "TEL", "EMAIL": details.append(value)
            default: break
            }
        }
        let parts = [name, details.isEmpty ? nil : details.joined(separator: ", ")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ": ")
    }

    /// "Missed voice call" or "Video call, 12:04".
    static func call(isVideo: Bool?, isFromMe: Bool, outcome: Int64?, seconds: Double) -> String {
        let kind = isVideo.map { $0 ? "Video call" : "Voice call" } ?? "Call"
        if seconds >= 1, seconds < 1e6 {
            let total = Int(seconds)
            let short = String(format: "%d:%02d", total / 60 % 60, total % 60)
            return "\(kind), " + (total < 3_600 ? short : String(format: "%d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60))
        }
        switch outcome {
        case 1: return isFromMe ? "\(kind), not answered" : "Missed \(kind.lowercased())"
        case 4: return "\(kind), declined"
        default: return kind
        }
    }
}
