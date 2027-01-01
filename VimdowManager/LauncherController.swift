import AppKit
import OSLog
import VimdowCore

/// Owns the launcher panel, its catalog, and the learned history, and opens what the user picks.
@MainActor
final class LauncherController {
    private final class Selection {
        let query: String
        let generation: UUID
        var superseded = false

        init(query: String, generation: UUID) {
            self.query = LauncherHistory.normalize(query)
            self.generation = generation
        }
    }

    /// Runs when the panel finishes, before anything is opened, so the coordinator can
    /// leave launcher mode and hide the panel first.
    var onFinish: (() -> Void)?
    private let panel = LauncherPanel()
    private let catalog = LauncherCatalog()
    private let store: SettingsStore
    private var selections: [Selection] = []
    private let openApplication: @MainActor (URL) async throws -> Void
    private let openSettings: @MainActor (URL) -> Bool
    private var icons: [String: NSImage] = [:]
    private lazy var settingsIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app")
    private let logger = Logger(subsystem: "rath.toys.VimdowManager", category: "Launcher")

    init(store: SettingsStore,
         openApplication: @escaping @MainActor (URL) async throws -> Void = { url in
             _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
         },
         openSettings: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.store = store
        self.openApplication = openApplication
        self.openSettings = openSettings
        panel.resultsProvider = { [unowned self] query in
            LauncherMatcher.rank(catalog.items, query: query, history: store.launcherHistory)
        }
        panel.iconProvider = { [unowned self] item in icon(for: item) }
        catalog.onChange = { [weak self] in self?.panel.reloadResults() }
        panel.onFinish = { [weak self] item in
            guard let self else { return }
            let query = panel.query // Read before the coordinator hides the panel.
            onFinish?()
            guard let item else { return }
            open(item, query: query)
        }
    }

    /// Scans ahead of the first use so the first keystroke already has results.
    func prewarm() { catalog.refresh() }

    func show() {
        catalog.refresh()
        panel.show()
    }

    func hide() { panel.hide() }

    private func icon(for item: LauncherItem) -> NSImage {
        if let cached = icons[item.id] { return cached }
        let image = item.kind == .application ? NSWorkspace.shared.icon(forFile: item.id) : settingsIcon
        icons[item.id] = image
        return image
    }

    func open(_ item: LauncherItem, query: String) {
        let selection = Selection(query: query, generation: store.launcherHistoryGeneration)
        selections.append(selection)
        switch item.kind {
        case .application:
            // The default configuration activates the app, or brings a running one forward.
            Task {
                do {
                    try await openApplication(URL(fileURLWithPath: item.id))
                    complete(selection, item: item, succeeded: true)
                } catch {
                    complete(selection, item: item, succeeded: false)
                    // Paths and localized errors can both reveal the selected application.
                    logger.error("Could not open application (error \((error as NSError).code))")
                    NSSound.beep()
                }
            }
        case .settingsPane:
            let opened = URL(string: "x-apple.systempreferences:\(item.id)").map(openSettings) ?? false
            complete(selection, item: item, succeeded: opened)
            if !opened {
                logger.error("Could not open System Settings pane")
                NSSound.beep()
            }
        }
    }

    private func complete(_ selection: Selection, item: LauncherItem, succeeded: Bool) {
        guard let index = selections.firstIndex(where: { $0 === selection }) else { return }
        let earlierSelections = selections.prefix(index)
        selections.remove(at: index)
        guard succeeded, selection.generation == store.launcherHistoryGeneration else { return }
        // Only a newer successful choice for this query supersedes an unfinished launch.
        for earlier in earlierSelections where earlier.query == selection.query { earlier.superseded = true }
        var history = store.launcherHistory
        if selection.superseded { history.recordUse(of: item.id) }
        else { history.record(query: selection.query, itemID: item.id) }
        store.setLauncherHistory(history)
        panel.reloadResults()
    }
}
