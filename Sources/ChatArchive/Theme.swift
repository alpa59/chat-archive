import SwiftUI

/// The spec's colours, sizes and spacing. No view holds a raw value.
enum Theme {
    static let background = color(light: 0xFFFFFF, dark: 0x1A1B1D)
    static let raised = color(light: 0xF5F5F4, dark: 0x222326)
    static let text = color(light: 0x1C1D1F, dark: 0xECECEA)
    static let secondary = color(light: 0x5A5C61, dark: 0xA9ABB0)
    static let muted = color(light: 0x6B6D72, dark: 0x8E9096)
    static let accent = color(light: 0x2B4C7E, dark: 0x8FB2E3)
    static let onAccent = color(light: 0xFFFFFF, dark: 0x1A1B1D)
    static let highlighter = color(light: 0xFFE58A, dark: 0x6B5410)
    static let problem = color(light: 0xA3332B, dark: 0xE58A82)
    static let hairline = text.opacity(0.1)

    static let body = Font.system(size: 13)
    static let bodyMedium = Font.system(size: 13, weight: .medium)
    static let meta = Font.system(size: 12)
    static let title = Font.system(size: 17, weight: .medium)
    static let stamp = Font.system(size: 12, design: .monospaced).monospacedDigit()

    enum Space {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let page: CGFloat = 24
    }

    enum Size {
        static let listRow: CGFloat = 32
        static let chatRow: CGFloat = 44
        static let stampColumn: CGFloat = 136
        static let thumbnail: CGFloat = 120
        static let nameColumn: CGFloat = 124
        static let sidebar: CGFloat = 260
        static let memberPanel: CGFloat = 360
        static let memberList: CGFloat = 320
        static let quoteBar: CGFloat = 2
        static let chatMenu: CGFloat = 200
        static let dateLabel: CGFloat = 64
        static let numberColumn: CGFloat = 24
        static let stepColumn: CGFloat = 136
        static let readingWidth: CGFloat = 560
        static let controlRadius: CGFloat = 8
        static let panelRadius: CGFloat = 12
        static let window = CGSize(width: 900, height: 600)
    }

    static let fade = Animation.easeOut(duration: 0.2)

    private static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
                green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: 1)
        })
    }
}

/// Dates look the same everywhere, in the Mac's time zone: "14 Mar 2025  09:41".
enum Stamp {
    static func full(_ date: Date) -> String { "\(day(date))  \(time.string(from: date))" }
    static func day(_ date: Date) -> String { day.string(from: date) }

    private static let day = formatter("d MMM yyyy")
    private static let time = formatter("HH:mm")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB_POSIX")
        formatter.dateFormat = format
        return formatter
    }
}

struct PrimaryButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Theme.onAccent)
            .keyboardShortcut(.defaultAction)
    }
}

extension View {
    func primaryButton() -> some View { modifier(PrimaryButton()) }

    func panel() -> some View {
        padding(Theme.Space.large)
            .background(Theme.raised, in: .rect(cornerRadius: Theme.Size.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.Size.panelRadius).strokeBorder(Theme.hairline))
    }
}
