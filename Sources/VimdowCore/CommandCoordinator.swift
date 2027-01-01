import Foundation

@MainActor
public final class CommandCoordinator {
    /// An uncounted move or resize whose repeats undo as one change.
    private final class StepRun {
        let window: UUID
        let direction: Direction
        let anchor: ResizeAnchor?
        let start: CGRect
        var expectedFrame: CGRect
        var recorded = false

        init(window: UUID, direction: Direction, anchor: ResizeAnchor?, start: CGRect) {
            self.window = window
            self.direction = direction
            self.anchor = anchor
            self.start = start
            expectedFrame = start
        }
    }

    public private(set) var mode: Mode = .normal
    public private(set) var lastQuery: String?
    public private(set) var markedWindows: [UUID] = []
    /// Optional integration work, only after a successful marked-window switch.
    public var onMarkedWindowFocus: ((UUID) -> Void)?
    private var prefix = RepeatPrefix()
    private var pageOffset: Int?
    private var page: [WindowInfo] = []
    private var previousWindow: UUID?
    private var screenLayout: [CGRect] = []
    private var screenHistory: [UUID: [Int: CGRect]] = [:]
    private var lastDisplayBehavior: DisplayMoveBehavior?
    private var undoHistory = UndoHistory()
    private var openRun: StepRun?
    private var pendingKey: SequenceKey?
    private var quickSwitchDismissal: Task<Void, Never>?
    var scheduleDismissal: @MainActor (Duration, @escaping @MainActor () -> Void) -> Task<Void, Never> = { delay, dismiss in
        Task { @MainActor in
            do { try await Task.sleep(for: delay) } catch { return }
            dismiss()
        }
    }
    private let preferences: () -> WindowPreferences
    private let windows: any WindowControlling
    private let presentation: any CommandPresenting

    public init(windows: any WindowControlling, presentation: any CommandPresenting,
                preferences: @escaping () -> WindowPreferences = { WindowPreferences() }) {
        self.windows = windows
        self.presentation = presentation
        self.preferences = preferences
    }

    public func handle(_ command: Command) {
        defer { recordInput() }
        // A key waiting for a second one is settled by the very next command, whatever it is.
        let pending = pendingKey
        pendingKey = nil
        switch command {
        case .move, .resize: break
        default: openRun = nil // Any other command ends a run of repeated steps.
        }
        do {
            switch command {
            case .settings:
                setSettingsActive(true)
                presentation.showSettings()
            case .launcher:
                if mode == .launcher {
                    finishLauncher() // The same key closes the panel again.
                } else if mode != .search && mode != .settings { // Text input and recording own the keyboard.
                    transition(to: .launcher)
                    presentation.showLauncher()
                }
            case .toggleDimming:
                presentation.toggleDimming() // A side effect in every mode; the mode never changes.
            case .enter:
                // Re-entering is idempotent; it must not duplicate handlers or reset a prefix.
                if mode == .normal { transition(to: .command) }
            case .escape:
                if mode == .search { finishSearch(nil) } else { transition(to: .normal) }
            case .cycle(let step):
                guard mode != .search && mode != .settings && mode != .launcher else { return }
                try cycle(step: step, count: prefix.take())
            case .cycleMarked(let step):
                guard mode != .search && mode != .settings && mode != .launcher else { return }
                transition(to: .normal)
                try cycleMarked(step: step)
            default:
                guard mode == .command || mode == .quickSwitch else { return }
                if let pending { try complete(pending, with: command) } else { try handleModal(command) }
            }
        } catch {
            prefix.reset()
            openRun = nil
            presentation.hideGuides()
            if mode == .quickSwitch { transition(to: .command) }
            if error as? WindowFailure == .permissionDenied { transition(to: .normal) }
            presentation.showFailure(error)
        }
    }

    /// A key without a command binding cancels a waiting two-key command and its count.
    /// It also extends numbered selection without consuming the input.
    public func handleUnboundInput() {
        if pendingKey != nil {
            pendingKey = nil
            prefix.reset()
        }
        recordInput()
    }

    /// Bound and unbound keys both extend numbered selection.
    public func recordInput() {
        guard mode == .quickSwitch else { return }
        quickSwitchDismissal?.cancel()
        quickSwitchDismissal = scheduleDismissal(.seconds(3)) { [weak self] in
            guard !Task.isCancelled, let self, self.mode == .quickSwitch else { return }
            self.transition(to: .normal)
        }
    }

    deinit { quickSwitchDismissal?.cancel() }

    private func handleModal(_ command: Command) throws {
        switch command {
        case .digit(let digit):
            if mode == .quickSwitch {
                guard !page.isEmpty, (1...page.count).contains(digit) else { return }
                let id = page[digit - 1].id
                transition(to: .normal)
                try windows.focus(id, movePointer: true)
            } else if digit == 0, prefix.value == nil {
                try place(.edge(.left)) // As in Vim, 0 is a motion unless it continues a count.
            } else {
                prefix.append(digit)
            }
        case .move(let direction):
            try transform(direction, anchor: nil)
        case .resize(let direction, let anchor):
            try transform(direction, anchor: anchor)
        case .place(let placement):
            try place(placement)
        case .sequence(let key):
            prefix.reset()
            leaveNumbers()
            if key != .only { pendingKey = key } // A lone O means nothing.
        case .undo:
            try restore(.undo)
        case .redo:
            try restore(.redo)
        case .quickSwitch:
            let list = try windows.windows()
            pageOffset = WindowSelection.nextPage(after: pageOffset, count: list.count)
            page = Array(list.dropFirst(pageOffset ?? 0).prefix(9))
            mode = .quickSwitch
            prefix.reset()
            presentation.setMode(mode)
            presentation.showGuides(page)
        case .search:
            do { previousWindow = try windows.focusedWindow().id }
            catch WindowFailure.permissionDenied { throw WindowFailure.permissionDenied }
            catch { previousWindow = nil }
            transition(to: .search)
            presentation.showSearch()
        case .repeatSearch(let step):
            let count = prefix.take()
            if let lastQuery { try cycle(step: step, count: count, query: lastQuery) }
        case .nextScreen:
            let window = try windows.focusedWindow()
            leaveNumbers()
            prefix.reset()
            try moveToNextScreen(window)
        case .toggleMark:
            try pruneMarks()
            let window = try windows.focusedWindow()
            let removing = markedWindows.contains(window.id)
            if removing { markedWindows.removeAll { $0 == window.id } }
            else { markedWindows.append(window.id) }
            windows.retainWindows(Set(markedWindows))
            transition(to: .normal)
            presentation.showNotice(removing ? "Unmarked" : "Marked", near: window.frame)
        case .quit:
            transition(to: .normal)
            presentation.quit()
        default: break
        }
    }

    private func moveToNextScreen(_ window: WindowInfo) throws {
        let frame = try windows.finishFrameChange(of: window.id) ?? window.frame
        let screens = windows.screenFrames()
        let behavior = preferences().displayBehavior
        if screens != screenLayout || behavior != lastDisplayBehavior {
            screenLayout = screens
            lastDisplayBehavior = behavior
            screenHistory.removeAll()
        }
        guard screens.count > 1,
              let current = WindowGeometry.screenIndex(for: frame, screens: screens) else { return }
        let next = (current + 1) % screens.count
        let initial = behavior == .fillDisplay ? screens[next]
            : WindowGeometry.transfer(frame, from: screens[current], to: screens[next])
        let target = screenHistory[window.id]?[next] ?? initial
        try windows.setFrame(target, of: window.id, animated: false, anchor: nil) { [weak self] change in
            guard let self, change.frame != frame else { return }
            if WindowGeometry.screenIndex(for: change.frame, screens: screens) == next {
                screenHistory[window.id, default: [:]][current] = frame
            }
            undoHistory.record(frame, canGlide: false, for: window.id)
        }
    }

    public func setSettingsActive(_ active: Bool) {
        if active {
            if mode == .search { finishSearch(nil) }
            if mode == .launcher { finishLauncher() }
            if mode != .settings { transition(to: .settings) }
        } else if mode == .settings {
            transition(to: .normal)
        }
    }

    public func resetDisplayHistory() {
        screenHistory.removeAll()
    }

    /// A numbered page is a snapshot. Never reuse its numbers on a different desktop.
    public func cancelNumberedSelection() {
        if mode == .quickSwitch { transition(to: .normal) }
    }

    /// The window service confirmed destruction or termination of the owning application.
    public func windowClosed(_ id: UUID) {
        if page.contains(where: { $0.id == id }) { cancelNumberedSelection() }
        screenHistory.removeValue(forKey: id)
        undoHistory.remove(id)
        if openRun?.window == id { openRun = nil }
        if previousWindow == id { previousWindow = nil }
        if markedWindows.contains(id) {
            markedWindows.removeAll { $0 == id }
            windows.retainWindows(Set(markedWindows))
        }
    }

    /// Closes the launcher. Whatever was chosen is opened by the presentation afterwards.
    public func finishLauncher() {
        guard mode == .launcher else { return }
        transition(to: .normal)
    }

    public func finishSearch(_ query: String?) {
        guard mode == .search else { return }
        let previous = previousWindow
        previousWindow = nil
        transition(to: .command)
        do {
            if let query, !query.isEmpty {
                lastQuery = query
                if try cycle(step: 1, count: 1, query: query, current: previous) { return }
            }
            if let previous {
                do { try windows.focus(previous, movePointer: false) }
                catch WindowFailure.unavailableWindow { /* The app may have closed during the search. */ }
            }
        } catch {
            if error as? WindowFailure == .permissionDenied { transition(to: .normal) }
            presentation.showFailure(error)
        }
    }

    private func transform(_ direction: Direction, anchor: ResizeAnchor?) throws {
        let counted = prefix.value != nil
        let count = prefix.take()
        leaveNumbers()
        let window = try windows.focusedWindow()
        let from: CGRect
        let run: StepRun
        if !counted, let existing = openRun, existing.window == window.id,
           existing.direction == direction, existing.anchor == anchor, existing.expectedFrame == window.frame {
            from = window.frame
            run = existing
        } else {
            from = try windows.finishFrameChange(of: window.id) ?? window.frame
            run = StepRun(window: window.id, direction: direction, anchor: anchor, start: from)
            openRun = counted ? nil : run
        }
        let settings = preferences()
        let step = anchor == nil ? settings.moveStep : settings.resizeStep
        var target = WindowGeometry.apply(direction, to: from, count: count, anchor: anchor, step: step)
        if let anchor, settings.resizeStopsAtDisplayEdges, let display = usableDisplay(around: from) {
            target = WindowGeometry.limitGrowth(from: from, to: target, within: display, anchor: anchor)
        }
        // A glide reports its target until it lands. Afterwards an app may have
        // constrained the frame, and a later external move must start a new run.
        run.expectedFrame = target
        try windows.setFrame(target, of: window.id, animated: settings.animatesSteps, anchor: anchor) { [weak self] change in
            run.expectedFrame = change.frame
            guard let self, !run.recorded else { return }
            if change.frame == run.start {
                if openRun === run { openRun = nil }
                return
            }
            undoHistory.record(run.start, canGlide: true, for: run.window)
            run.recorded = true
        }
    }

    public func glideFailed(in id: UUID, error: any Error) {
        if openRun?.window == id { openRun = nil }
        if error as? WindowFailure == .permissionDenied { transition(to: .normal) }
        presentation.showFailure(error)
    }

    /// Finishes a two-key command, or drops both keys when they form none.
    private func complete(_ pending: SequenceKey, with command: Command) throws {
        switch (pending, command) {
        case (.g, .sequence(.g)): try place(.edge(.up))
        case (.z, .sequence(.z)): try place(.center)
        case (.window, .sequence(.only)): try place(.fill)
        // Shift–H/J/K/L already resize, and a key combination registers only
        // once, so after Control–W their resize command tiles instead.
        case (.window, .resize(let direction, .bottomRight)): try place(.half(direction))
        default: prefix.reset()
        }
    }

    /// Moves or tiles the focused window on the display holding most of it.
    private func place(_ placement: Placement) throws {
        prefix.reset()
        leaveNumbers()
        openRun = nil
        let window = try windows.focusedWindow()
        let from = try windows.finishFrameChange(of: window.id) ?? window.frame
        guard let display = usableDisplay(around: from) else { return }
        let target = WindowGeometry.place(placement, frame: from, within: display)
        try windows.setFrame(target, of: window.id, animated: preferences().animatesSteps, anchor: nil) { [weak self] change in
            if change.frame != from { self?.undoHistory.record(from, canGlide: true, for: window.id) }
        }
    }

    /// The area outside the menu bar and Dock of the display holding most of `frame`.
    private func usableDisplay(around frame: CGRect) -> CGRect? {
        let full = windows.screenFrames()
        let visible = windows.visibleScreenFrames()
        // A Dock on one screen must not bias ownership toward its neighbor.
        // If a display ID was unavailable the lists may no longer line up.
        let bounds = full.count == visible.count ? full : visible
        return WindowGeometry.screenIndex(for: frame, screens: bounds).map { visible[$0] }
    }

    /// Undoes or redoes changes to the focused window, committing the history
    /// only after the window accepts the frame.
    private func restore(_ travel: UndoHistory.Travel) throws {
        let count = prefix.take()
        leaveNumbers()
        let window = try windows.focusedWindow()
        let from = try windows.finishFrameChange(of: window.id) ?? window.frame
        var history = undoHistory
        guard let target = history.travel(travel, count: count, for: window.id, from: from) else { return }
        try windows.setFrame(target.frame, of: window.id, animated: target.canGlide && preferences().animatesSteps,
                             anchor: nil) { [weak self] change in
            guard case .applied(let applied) = change, applied != from || applied == target.frame else { return }
            // Another window may have changed since this glide started.
            _ = self?.undoHistory.travel(travel, count: count, for: window.id, from: from)
        }
    }

    @discardableResult
    private func cycle(step: Int, count: Int, query: String? = nil, current: UUID? = nil) throws -> Bool {
        leaveNumbers()
        let list = try windows.windows()
        let focused = current ?? list.first(where: \.isFocused)?.id
        guard let index = WindowSelection.index(in: list, current: focused, step: step, count: count, query: query)
        else { return false }
        try windows.focus(list[index].id, movePointer: false)
        return true
    }

    private func pruneMarks() throws {
        var closed: Set<UUID> = []
        for id in markedWindows {
            do {
                if try !windows.isWindowAlive(id) { closed.insert(id) }
            } catch WindowFailure.permissionDenied {
                throw WindowFailure.permissionDenied
            } catch {
                // A timeout or unsupported attribute does not prove a window closed.
            }
        }
        markedWindows.removeAll { closed.contains($0) }
        windows.retainWindows(Set(markedWindows))
    }

    private func cycleMarked(step: Int) throws {
        guard step != 0 else { return }
        let visible = try windows.windows()
        try pruneMarks()
        let visibleIDs = Set(visible.map(\.id))
        var available = markedWindows.filter { visibleIDs.contains($0) }
        if step < 0 { available.reverse() }
        let current = visible.first(where: \.isFocused)?.id
        let start = current.flatMap { available.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let candidates = Array(available.dropFirst(start)) + Array(available.prefix(start))
        for id in candidates {
            if id == current { return }
            do {
                try windows.focus(id, movePointer: false)
                if let target = visible.first(where: { $0.id == id }) {
                    presentation.flashWindow(target.frame)
                }
                onMarkedWindowFocus?(id)
                return
            } catch WindowFailure.unavailableWindow {
                // An unavailable attribute is not proof of closure. Confirm before
                // dropping the mark, then try the next target this same press.
                if try windows.isWindowAlive(id) { throw WindowFailure.unavailableWindow }
                markedWindows.removeAll { $0 == id }
                windows.retainWindows(Set(markedWindows))
            }
        }
        presentation.showNotice(markedWindows.isEmpty ? "No marked windows" : "No marked windows on this desktop",
                                near: nil)
    }

    private func leaveNumbers() {
        if mode == .quickSwitch { transition(to: .command) }
    }

    private func transition(to next: Mode) {
        quickSwitchDismissal?.cancel()
        quickSwitchDismissal = nil
        let previous = mode
        mode = next
        prefix.reset()
        openRun = nil
        pendingKey = nil
        pageOffset = nil
        page = []
        presentation.hideGuides()
        presentation.setMode(next)
        if previous == .search { presentation.hideSearch() }
        if previous == .launcher { presentation.hideLauncher() }
    }
}
