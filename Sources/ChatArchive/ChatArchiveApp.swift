import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--self-check") { SelfCheck.run() }
        ChatArchiveApp.main()
    }
}

struct ChatArchiveApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window(model.demo == nil ? "Chat Archive" : "Chat Archive (Demo data)", id: "main") {
            RootView(model: model)
                .frame(minWidth: Theme.Size.window.width, minHeight: Theme.Size.window.height)
                .tint(Theme.accent)
                .task { if model.demo != nil { await DemoSnapshot.takeIfAsked { model.isDemoReady } } }
        }
        .defaultSize(Theme.Size.window)
    }
}

struct RootView: View {
    let model: AppModel

    var body: some View {
        switch model.state {
        case .locked: LockView(unlocked: model.unlocked)
        case .failed(let words):
            Note(words)
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        case .open(let workspace): WorkspaceView(workspace: workspace)
        }
    }
}

private struct WorkspaceView: View {
    let workspace: Workspace

    private var close: (() -> Void)? {
        workspace.search.phones.isEmpty ? nil : { workspace.closeImport() }
    }

    var body: some View {
        Group {
            if let showsImport = workspace.showsImport {
                if showsImport {
                    ImportView(model: workspace.importer, close: close)
                } else {
                    SearchView(model: workspace.search, importAgain: { workspace.showsImport = true })
                }
            } else {
                Theme.background
            }
        }
        .environment(workspace.media)
        .task { await workspace.start() }
        .onChange(of: workspace.importer.steps.current) { _, step in
            if step == .putBack { Task { await workspace.search.reload() } }
        }
        .onChange(of: workspace.search.phones.isEmpty) { _, isEmpty in
            if isEmpty { workspace.showsImport = true }
        }
    }
}
