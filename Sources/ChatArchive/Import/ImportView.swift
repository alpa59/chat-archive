import ArchiveCore
import SwiftUI

/// The guide: finished steps are one line, only the current one is open.
struct ImportView: View {
    @Bindable var model: ImportModel
    /// Nil on a first import, when there is nothing to go back to.
    var close: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: "Import from an iPhone")
                    .font(Theme.title)
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let close, model.progress == nil {
                    Button("Back to search", action: close)
                }
            }
            .padding(Theme.Space.page)

            // The chat list scrolls by itself.
            if model.steps.current == .chooseChats {
                stepList
            } else {
                ScrollView { stepList }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .animation(reduceMotion ? nil : Theme.fade, value: model.steps.current)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            ForEach(ImportStep.allCases, id: \.self) { step in
                StepRow(step: step, current: model.steps.current, summary: summary(of: step)) {
                    VStack(alignment: .leading, spacing: Theme.Space.large) {
                        if let problem = model.steps.problem { ProblemView(problem: problem, model: model) }
                        content(of: step)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.page)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func summary(of step: ImportStep) -> String {
        switch step {
        case .connect: model.phoneName
        case .backUp: model.steps.chosenBackup?.finishedAt.map(Stamp.full) ?? "Done"
        case .chooseChats: model.chosen.count == 1 ? "1 chat" : "\(model.chosen.count.formatted()) chats"
        case .prepare, .putBack: "Done"
        }
    }

    @ViewBuilder private func content(of step: ImportStep) -> some View {
        switch step {
        case .connect: ConnectStep(model: model)
        case .prepare: PrepareStep(model: model)
        case .backUp: BackUpStep(model: model)
        case .chooseChats: ChooseChatsStep(model: model)
        case .putBack: PutBackStep(model: model, close: close)
        }
    }
}

private struct StepRow<Content: View>: View {
    let step: ImportStep
    let current: ImportStep
    let summary: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: "\(step.rawValue + 1)")
                .font(Theme.stamp)
                .foregroundStyle(step == current ? Theme.accent : Theme.muted)
                .frame(width: Theme.Size.numberColumn, alignment: .leading)
                .accessibilityHidden(true)
            Text(verbatim: step.title)
                .font(step == current ? Theme.bodyMedium : Theme.body)
                .foregroundStyle(step == current ? Theme.text : step.rawValue < current.rawValue
                    ? Theme.secondary : Theme.muted)
                .frame(width: Theme.Size.stepColumn, alignment: .leading)
                .accessibilityLabel("Step \(step.rawValue + 1) of 5, \(step.title)")
                .accessibilityAddTraits(step == current ? [.isHeader, .isSelected] : [])
            if step == current {
                content
                    .padding(.bottom, Theme.Space.large)
                    .transition(.opacity)
            } else if step.rawValue < current.rawValue {
                Text(verbatim: summary).font(Theme.body).foregroundStyle(Theme.secondary)
            }
        }
        .frame(minHeight: Theme.Space.page, alignment: .top)
    }
}

/// Numbered instructions in a panel.
struct Instructions: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            ForEach(Array(lines.enumerated()), id: \.offset) { number, line in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: "\(number + 1)")
                        .font(Theme.stamp)
                        .foregroundStyle(Theme.muted)
                        .frame(width: Theme.Size.numberColumn, alignment: .leading)
                    Text(verbatim: line).font(Theme.body).foregroundStyle(Theme.text)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: Theme.Size.readingWidth - 2 * Theme.Space.large, alignment: .leading)
        .panel()
    }
}

struct Note: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(Theme.body)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Theme.Size.readingWidth, alignment: .leading)
    }
}

struct Waiting: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            ProgressView().controlSize(.small)
            Text(verbatim: text).font(Theme.body).foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ProblemView: View {
    let problem: ImportError
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                Text(verbatim: problem.words).fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.body)
            .foregroundStyle(Theme.problem)
            .accessibilityElement(children: .combine)
            HStack(spacing: Theme.Space.small) {
                if model.steps.current == .chooseChats {
                    // For an encrypted backup the password field does this.
                    if model.steps.chosenBackup?.isEncrypted != true { Button("Try again", action: model.tryAgain) }
                    Button("Start over", action: model.startOver)
                }
                Button("Copy error report", action: model.copyReport)
            }
        }
        .frame(maxWidth: Theme.Size.readingWidth, alignment: .leading)
    }
}

extension ImportStep {
    var title: String {
        switch self {
        case .connect: "Connect"
        case .prepare: "Prepare"
        case .backUp: "Back up"
        case .chooseChats: "Choose chats"
        case .putBack: "Put settings back"
        }
    }
}

extension ImportError {
    var words: String {
        switch self {
        case .backupEncrypted: "This backup is encrypted. Type the password set for Encrypt local backup in Finder"
        case .wrongPassword: "The password is not right. Type the one set for Encrypt local backup in Finder"
        case .chatsMissing:
            "WhatsApp is on this phone, but its chats are not in the backup. "
                + "End-to-end encrypted backup is probably still on"
        case .whatsAppNotFound: "WhatsApp was not found in this backup"
        case .unfamiliarDatabase: "WhatsApp has changed how it stores chats. Nothing was imported"
        case .notEnoughSpace(let bytes):
            "Free up \(bytes.formatted(.byteCount(style: .file))) on this Mac and try again"
        case .backupUnfinished: "This backup is not finished. Wait until Finder is done and try again"
        case .unreadable: "The backup could not be read. Nothing was imported"
        }
    }
}

extension WhatsAppVariant {
    var title: String { self == .personal ? "WhatsApp" : "WhatsApp Business" }
}
