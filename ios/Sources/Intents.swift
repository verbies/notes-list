import AppIntents
import Foundation

// Siri, Spotlight and the Shortcuts app.

struct AddItemIntent: AppIntent {
    static var title: LocalizedStringResource = "Add to List"
    static var description = IntentDescription("Adds an item to your Notes list, with an optional reminder.")

    @Parameter(title: "Item", requestValueDialog: "What should I add?")
    var item: String

    @Parameter(title: "Remind me in (minutes)", inclusiveRange: (1, 10080))
    var minutes: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$item) to the list") { \.$minutes }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var op: [String: Any] = ["op": "add", "title": item]
        if let minutes { op["due"] = (Date().timeIntervalSince1970 + Double(minutes) * 60) * 1000 }
        SharedStore.addOp(op)
        await MainActor.run { NotificationCenter.default.post(name: .notesOps, object: nil) }
        return .result(dialog: minutes == nil ? "Added \(item)." : "Added \(item). I'll remind you in \(minutes!) minutes.")
    }
}

struct StartTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Focus Timer"
    static var description = IntentDescription("Opens Notes and starts a focus timer.")
    static var openAppWhenRun = true

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 180))
    var minutes: Int

    static var parameterSummary: some ParameterSummary { Summary("Start a \(\.$minutes) minute timer") }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.open("timer/\(minutes)")
        return .result()
    }
}

struct NewItemIntent: AppIntent {
    static var title: LocalizedStringResource = "New Item"
    static var description = IntentDescription("Opens Notes with a new item ready to type.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.open("new")
        return .result()
    }
}

struct OpenNotepadIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Notepad"
    static var description = IntentDescription("Opens the Notes tab, ready to write.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.open("notepad")
        return .result()
    }
}

struct NotesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddItemIntent(),
                    phrases: ["Add to \(.applicationName)", "Add an item in \(.applicationName)", "Remind me in \(.applicationName)"],
                    shortTitle: "Add to List", systemImageName: "plus.circle")
        AppShortcut(intent: StartTimerIntent(),
                    phrases: ["Start a timer in \(.applicationName)", "Start focusing in \(.applicationName)"],
                    shortTitle: "Start Timer", systemImageName: "hourglass")
        AppShortcut(intent: NewItemIntent(),
                    phrases: ["New item in \(.applicationName)"],
                    shortTitle: "New Item", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenNotepadIntent(),
                    phrases: ["Open the \(.applicationName) notepad"],
                    shortTitle: "Notepad", systemImageName: "note.text")
    }
}
