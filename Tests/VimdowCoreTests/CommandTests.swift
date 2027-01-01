import Foundation
import CoreGraphics
import Testing
@testable import VimdowCore

@Test func repeatPrefixIsConsumedAndCannotOverflow() {
    var prefix = RepeatPrefix()
    prefix.append(1)
    prefix.append(2)
    #expect(prefix.take() == 12)
    #expect(prefix.take() == 1)
    prefix.append(0)
    #expect(prefix.take() == 1)
    for _ in 0..<100 { prefix.append(9) }
    #expect(prefix.take() > 0)
}

@Test @MainActor func settingsUseIndependentStepsAndUpdateWithoutRestarting() {
    let windows = FakeWindows()
    var settings = WindowPreferences(moveStep: 7, resizeStep: 3)
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    controller.handle(.enter)
    controller.handle(.digit(2))
    controller.handle(.move(.right))
    #expect(windows.frames.last?.minX == 14)
    controller.handle(.digit(3))
    controller.handle(.resize(.down, .topLeft))
    #expect(windows.frames.last?.height == 309)
    settings = WindowPreferences(moveStep: 50, resizeStep: 10)
    controller.handle(.move(.right))
    #expect(windows.frames.last?.minX == 64)
    #expect(WindowPreferences(moveStep: 0, resizeStep: 201) == WindowPreferences())
}

@Test @MainActor func settingsSuspendCommandsAndClearModalStateWithoutPermission() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    controller.handle(.settings)
    #expect(controller.mode == .settings)
    #expect(ui.guides.isEmpty)
    windows.failure = .permissionDenied
    controller.handle(.settings)
    controller.handle(.cycle(1))
    controller.handle(.move(.left))
    #expect(ui.errors.isEmpty)
    controller.setSettingsActive(false)
    #expect(controller.mode == .normal)
    windows.failure = nil
    controller.handle(.enter)
    controller.handle(.digit(9))
    controller.handle(.settings)
    controller.setSettingsActive(false)
    controller.handle(.enter)
    controller.handle(.move(.right))
    #expect(windows.frames.last?.minX == 20)
    controller.handle(.search)
    controller.handle(.settings)
    #expect(!ui.searchVisible)
    #expect(controller.mode == .settings)
}

@Test @MainActor func keepSizePreservesOffsetsAndRoundTripsWhileBehaviorChangesResetHistory() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: -1440, y: -300, width: 1440, height: 900))
    let original = windows.list[0].frame
    var settings = WindowPreferences(displayBehavior: .keepSize)
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    controller.handle(.enter)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == original.offsetBy(dx: -1440, dy: -300))
    controller.handle(.nextScreen)
    #expect(windows.frames.last == original)
    settings = WindowPreferences(displayBehavior: .fillDisplay)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[1])
    controller.resetDisplayHistory()
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[0])
}

@Test func keepSizeFitsSmallDisplaysAndOffscreenWindows() {
    let source = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let target = CGRect(x: -800, y: -600, width: 800, height: 600)
    #expect(WindowGeometry.transfer(source, from: source, to: target) == target)
    let partlyOffscreen = CGRect(x: 1700, y: 900, width: 400, height: 300)
    #expect(WindowGeometry.transfer(partlyOffscreen, from: source, to: target)
            == CGRect(x: -400, y: -300, width: 400, height: 300))
}

@Test func movementAndResizePreserveTheirAnchors() {
    let frame = CGRect(x: -500, y: 100, width: 400, height: 300)
    #expect(WindowGeometry.apply(.down, to: frame, count: 12) == frame.offsetBy(dx: 0, dy: 240))
    let topLeft = WindowGeometry.apply(.left, to: frame, count: 2, anchor: .topLeft)
    #expect(topLeft.origin == frame.origin)
    #expect(topLeft.width == 360)
    let bottomRight = WindowGeometry.apply(.left, to: frame, count: 2, anchor: .bottomRight)
    #expect(bottomRight.maxX == frame.maxX)
    #expect(bottomRight.maxY == frame.maxY)
    #expect(bottomRight.width == 440)
    let clamped = WindowGeometry.apply(.right, to: frame, count: 100, anchor: .bottomRight)
    #expect(clamped.width == 1)
    #expect(clamped.maxX == frame.maxX)
}

@Test func growthStopsAtDisplayEdgesWithoutMovingOtherEdges() {
    let display = CGRect(x: -1440, y: -300, width: 1440, height: 875)
    let frame = CGRect(x: -1400, y: -250, width: 400, height: 300)
    func limited(_ direction: Direction, _ anchor: ResizeAnchor, count: Int = 10, from start: CGRect = frame) -> CGRect {
        let resized = WindowGeometry.apply(direction, to: start, count: count, anchor: anchor)
        return WindowGeometry.limitGrowth(from: start, to: resized, within: display, anchor: anchor)
    }
    #expect(limited(.left, .bottomRight) == CGRect(x: -1440, y: -250, width: 440, height: 300))
    #expect(limited(.up, .bottomRight) == CGRect(x: -1400, y: -300, width: 400, height: 350))
    #expect(limited(.left, .bottomRight, count: .max) == limited(.left, .bottomRight))
    #expect(limited(.up, .bottomRight, count: .max) == limited(.up, .bottomRight))
    #expect(limited(.right, .topLeft, count: 100) == CGRect(x: -1400, y: -250, width: 1400, height: 300))
    #expect(limited(.down, .topLeft, count: 100) == CGRect(x: -1400, y: -250, width: 400, height: 825))
    // Growth that stays inside the display and shrinking are unchanged.
    #expect(limited(.left, .bottomRight, count: 1) == CGRect(x: -1420, y: -250, width: 420, height: 300))
    #expect(limited(.left, .topLeft) == WindowGeometry.apply(.left, to: frame, count: 10, anchor: .topLeft))
    // An edge already past the display neither grows further nor snaps back,
    // and shrinking it may cross the display edge.
    let outside = frame.offsetBy(dx: -100, dy: 0)
    #expect(limited(.left, .bottomRight, from: outside) == outside)
    #expect(limited(.right, .bottomRight, from: outside) == CGRect(x: -1300, y: -250, width: 200, height: 300))
}

@Test func screensUseQuartzCoordinatesIncludingNegativeOrigins() {
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let left = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
    #expect(WindowGeometry.screenIndex(for: CGRect(x: -1000, y: 0, width: 200, height: 200),
                                       screens: [primary, left]) == 1)
    #expect(WindowGeometry.screenIndex(for: primary, screens: [primary, left]) == 0)
    #expect(WindowGeometry.screenIndex(for: primary, screens: []) == nil)
    #expect(WindowGeometry.screenIndex(for: CGRect(x: -20, y: 100, width: 600, height: 300),
                                       screens: [primary, left]) == 0)
    #expect(WindowGeometry.screenIndex(for: CGRect(x: -2200, y: 0, width: 200, height: 200),
                                       screens: [primary, left]) == 1)
    #expect(WindowGeometry.appKitFrame(from: left, primaryHeight: 900) == CGRect(x: -1920, y: 0, width: 1920, height: 1080))
    // A visible frame above a 60-point Dock and below a 25-point menu bar.
    #expect(WindowGeometry.quartzFrame(from: CGRect(x: 0, y: 60, width: 1440, height: 815), primaryHeight: 900)
            == CGRect(x: 0, y: 25, width: 1440, height: 815))
}

@Test func selectionUsesIdentityAndWrapsSearch() {
    let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    let list = ["Terminal", "Finder", "Terminal"].map { WindowInfo(id: UUID(), name: $0, frame: frame) }
    #expect(WindowSelection.index(in: [], current: nil, step: 1) == nil)
    #expect(WindowSelection.index(in: list, current: list[1].id, step: -1, count: Int.max) == 0)
    #expect(WindowSelection.index(in: list, current: list[1].id, step: 1, count: Int.max) == 2)
    #expect(WindowSelection.index(in: list, current: list[0].id, step: 1, query: "terminal") == 2)
    #expect(WindowSelection.index(in: list, current: list[0].id, step: -1, query: "TERM") == 2)
    #expect(WindowSelection.index(in: list, current: list[0].id, step: 1, count: 2, query: "Terminal") == 0)
    #expect(WindowSelection.index(in: list, current: nil, step: 1, query: "missing") == nil)
}

@Test func countedFocusStartsAtTheNearestEndWithoutACurrentWindow() {
    let list = (0..<3).map { WindowInfo(id: UUID(), name: "App \($0)", frame: .zero) }
    for current in [nil, UUID()] {
        #expect(WindowSelection.index(in: list, current: current, step: 1) == 0)
        #expect(WindowSelection.index(in: list, current: current, step: -1) == 2)
        #expect(WindowSelection.index(in: list, current: current, step: 1, count: 2) == 1)
        #expect(WindowSelection.index(in: list, current: current, step: -1, count: 2) == 1)
        #expect(WindowSelection.index(in: list, current: current, step: 1, count: .max) == 2)
        #expect(WindowSelection.index(in: list, current: current, step: -1, count: .max) == 0)
    }
}

@Test @MainActor func displayRoundTripRestoresEachDisplaysLatestFrame() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: -1440, y: -300, width: 1440, height: 900))
    let original = windows.list[0]
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[1])
    let edited = CGRect(x: -1300, y: -200, width: 900, height: 600)
    windows.list[0] = WindowInfo(id: original.id, name: original.name, frame: edited)
    controller.handle(.escape)
    controller.handle(.enter)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == original.frame)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == edited)
    #expect(ui.errors.isEmpty)
}

@Test @MainActor func displayHistoryIsIndependentForEachWindowAndCyclesThreeDisplays() {
    let windows = FakeWindows()
    windows.screens += [CGRect(x: -1440, y: 0, width: 1440, height: 900),
                        CGRect(x: 0, y: -1200, width: 1920, height: 1200)]
    let originals = Array(windows.list.prefix(2))
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.nextScreen)
    windows.list.swapAt(0, 1)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[1])
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[2])
    controller.handle(.nextScreen)
    #expect(windows.frames.last == originals[1].frame)
    windows.list.swapAt(0, 1)
    controller.handle(.nextScreen)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == originals[0].frame)
}

@Test @MainActor func displayChangesClearHistoryAndSingleDisplayDoesNotResize() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.nextScreen)
    #expect(windows.frames.isEmpty)
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    controller.handle(.nextScreen)
    windows.screens[0].size.height = 1200
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[0])
    windows.screens = []
    let count = windows.frames.count
    controller.handle(.nextScreen)
    #expect(windows.frames.count == count)
}

@Test @MainActor func reconnectedLayoutDiscardsFramesEvenWithNoCommandsWhileDisconnected() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.nextScreen)
    let secondary = windows.screens.removeLast()
    controller.resetDisplayHistory()
    windows.screens.append(secondary)
    controller.resetDisplayHistory()
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[0])
}

@Test @MainActor func closedWindowLosesItsHistoriesWhileOtherWindowsKeepTheirs() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let closed = windows.list[0], surviving = windows.list[1]
    controller.handle(.enter)
    controller.handle(.nextScreen)
    windows.list.swapAt(0, 1)
    controller.handle(.nextScreen)
    controller.windowClosed(closed.id)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == surviving.frame)
    windows.list.swapAt(0, 1) // Reuse the closed identity to detect stale undo and display entries.
    let writes = windows.frames.count
    controller.handle(.undo)
    #expect(windows.frames.count == writes)
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[0])
}

@Test @MainActor func failedDisplayMoveDoesNotSaveAnUnvisitedFrame() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    let original = windows.list[0]
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    windows.frameFailure = .unsupportedOperation
    controller.handle(.nextScreen)
    #expect(windows.frames.isEmpty)
    #expect(ui.errors.last as? WindowFailure == .unsupportedOperation)
    windows.frameFailure = nil
    // A manual move after the failed command must not restore a phantom visit.
    windows.list[0] = WindowInfo(id: original.id, name: original.name, frame: windows.screens[1])
    controller.handle(.nextScreen)
    #expect(windows.frames.last == windows.screens[0])
}

@Test @MainActor func resizeStopsAtTheUsableEdgesOfTheWindowsDisplay() {
    let windows = FakeWindows()
    windows.visibleScreens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    let window = windows.list[0]
    func place(_ frame: CGRect) { windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: frame) }
    var settings = WindowPreferences()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    controller.handle(.enter)
    place(CGRect(x: 30, y: 40, width: 400, height: 300))
    controller.handle(.digit(5))
    controller.handle(.resize(.left, .bottomRight))
    #expect(windows.frames.last == CGRect(x: 0, y: 40, width: 430, height: 300))
    // The menu bar stops the top edge, and held keys stay there.
    for _ in 0..<2 { controller.handle(.resize(.up, .bottomRight)) }
    #expect(windows.frames.last == CGRect(x: 0, y: 25, width: 430, height: 315))
    for direction in [Direction.right, .down] {
        controller.handle(.digit(9))
        controller.handle(.digit(9))
        controller.handle(.resize(direction, .topLeft))
    }
    #expect(windows.frames.last == windows.visibleScreens[0])
    // Moves are not limited, and an edge already past the display stays put.
    controller.handle(.move(.left))
    controller.handle(.resize(.left, .bottomRight))
    #expect(windows.frames.last == windows.visibleScreens[0].offsetBy(dx: -20, dy: 0))
    // The display containing most of the window sets the limits.
    place(CGRect(x: 2000, y: 100, width: 400, height: 300))
    controller.handle(.digit(9))
    controller.handle(.resize(.left, .bottomRight))
    #expect(windows.frames.last == CGRect(x: 1920, y: 100, width: 480, height: 300))
    settings = WindowPreferences(resizeStopsAtDisplayEdges: false)
    controller.handle(.digit(9))
    controller.handle(.resize(.left, .bottomRight))
    #expect(windows.frames.last == CGRect(x: 1740, y: 100, width: 660, height: 300))
}

@Test @MainActor func dockDoesNotChangeWhichDisplayOwnsAStraddlingWindow() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1920, height: 1080))
    windows.visibleScreens.append(CGRect(x: 1920, y: 25, width: 1920, height: 1055))
    // 210 points on the first display, 190 on the second. The Dock on the
    // first display reverses the comparison if excluded before measuring.
    let frame = CGRect(x: 1710, y: 780, width: 400, height: 300)
    windows.list[0] = WindowInfo(id: UUID(), name: "Finder", frame: frame)
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.resize(.right, .topLeft))
    #expect(windows.list[0].frame == frame)
    controller.handle(.place(.fill))
    #expect(windows.list[0].frame == windows.visibleScreens[0])
}

@Test @MainActor func stepsGlideUnlessTurnedOffAndDisplayMovesJump() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    var settings = WindowPreferences()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    controller.handle(.enter)
    controller.handle(.move(.right))
    controller.handle(.resize(.down, .topLeft))
    controller.handle(.nextScreen)
    settings = WindowPreferences(animatesSteps: false)
    controller.handle(.resize(.left, .bottomRight))
    #expect(windows.animations == [true, true, false, false])
}

@Test @MainActor func undoRestoresEarlierFramesAndRedoReappliesThem() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let original = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.move(.right))
    let moved = windows.list[0].frame
    controller.handle(.resize(.down, .topLeft))
    let resized = windows.list[0].frame
    controller.handle(.undo)
    #expect(windows.list[0].frame == moved)
    // Undo leaves numbered selection like the other window commands.
    controller.handle(.quickSwitch)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    #expect(controller.mode == .command)
    #expect(ui.guides.isEmpty)
    let applied = windows.frames.count
    controller.handle(.undo)
    #expect(windows.frames.count == applied)
    controller.handle(.redo)
    #expect(windows.list[0].frame == moved)
    controller.handle(.redo)
    #expect(windows.list[0].frame == resized)
    controller.handle(.redo)
    #expect(windows.frames.count == applied + 2)
    // Undo and redo wait for command mode.
    controller.handle(.escape)
    controller.handle(.undo)
    #expect(windows.list[0].frame == resized)
    #expect(ui.errors.isEmpty)
}

@Test @MainActor func repeatedStepsUndoTogetherUntilACountOrAnotherCommand() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0].frame
    controller.handle(.enter)
    // Taps or a held key repeating one step form a single change.
    for _ in 0..<5 { controller.handle(.move(.right)) }
    let slidRight = windows.list[0].frame
    for _ in 0..<3 { controller.handle(.move(.down)) }
    let slidDown = windows.list[0].frame
    // A count makes its own change, and a later step does not join it.
    controller.handle(.digit(3))
    controller.handle(.move(.down))
    let counted = windows.list[0].frame
    controller.handle(.move(.down))
    #expect(windows.list[0].frame == original.offsetBy(dx: 100, dy: 140))
    for expected in [counted, slidDown, slidRight, original] {
        controller.handle(.undo)
        #expect(windows.list[0].frame == expected)
    }
    // Leaving command mode ends a change.
    controller.handle(.move(.left))
    controller.handle(.escape)
    controller.handle(.enter)
    controller.handle(.move(.left))
    controller.handle(.undo)
    #expect(windows.list[0].frame == original.offsetBy(dx: -20, dy: 0))
    // So does any other command in between.
    controller.handle(.move(.left))
    controller.handle(.redo)
    controller.handle(.move(.left))
    controller.handle(.undo)
    #expect(windows.list[0].frame == original.offsetBy(dx: -40, dy: 0))
}

@Test @MainActor func eachWindowKeepsItsOwnHistory() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let first = windows.list[0], second = windows.list[1]
    controller.handle(.enter)
    controller.handle(.move(.right))
    // The same step on another window starts that window's own change.
    windows.list.swapAt(0, 1)
    controller.handle(.move(.right))
    controller.handle(.move(.right))
    controller.handle(.undo)
    #expect(windows.list[0].frame == second.frame)
    #expect(windows.list[1].frame == first.frame.offsetBy(dx: 20, dy: 0))
    let applied = windows.frames.count
    controller.handle(.undo)
    #expect(windows.frames.count == applied)
    windows.list.swapAt(0, 1)
    controller.handle(.undo)
    #expect(windows.list[0].frame == first.frame)
    windows.list.swapAt(0, 1)
    controller.handle(.redo)
    #expect(windows.list[0].frame == second.frame.offsetBy(dx: 40, dy: 0))
}

@Test @MainActor func countsTravelSeveralChangesAndANewChangeClearsRedo() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.move(.right))
    let moved = windows.list[0].frame
    controller.handle(.move(.down))
    controller.handle(.resize(.right, .topLeft))
    let last = windows.list[0].frame
    controller.handle(.digit(2))
    controller.handle(.undo)
    #expect(windows.list[0].frame == moved)
    // Counts beyond the history stop at its end.
    controller.handle(.digit(9))
    controller.handle(.redo)
    #expect(windows.list[0].frame == last)
    controller.handle(.digit(9))
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    controller.handle(.move(.up))
    let applied = windows.frames.count
    controller.handle(.redo)
    #expect(windows.frames.count == applied)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
}

@Test @MainActor func undoGlidesLikeTheChangesItPassesAndFollowsTheSetting() {
    let windows = FakeWindows()
    windows.screens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    var settings = WindowPreferences()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    let original = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.move(.right))
    let moved = windows.list[0].frame
    controller.handle(.nextScreen)
    controller.handle(.undo)
    #expect(windows.list[0].frame == moved)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    // Passing a display move in one count jumps the whole way.
    controller.handle(.digit(2))
    controller.handle(.redo)
    #expect(windows.list[0].frame == windows.screens[1])
    controller.handle(.digit(2))
    controller.handle(.undo)
    controller.handle(.redo)
    settings = WindowPreferences(animatesSteps: false)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    #expect(windows.animations == [true, false, false, true, false, false, true, false])
}

@Test @MainActor func rejectedChangesLeaveTheHistoryAlone() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let original = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.move(.right))
    windows.frameFailure = .unsupportedOperation
    controller.handle(.undo)
    #expect(ui.errors.last as? WindowFailure == .unsupportedOperation)
    windows.frameFailure = nil
    controller.handle(.redo)
    #expect(windows.frames.count == 1)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    // A move the window rejects is not a change, so redo remains.
    windows.frameFailure = .unsupportedOperation
    controller.handle(.move(.left))
    windows.frameFailure = nil
    controller.handle(.redo)
    #expect(windows.list[0].frame == original.offsetBy(dx: 20, dy: 0))
}

@Test @MainActor func undoAndRedoKeepFramesSetByOtherMeans() {
    let windows = FakeWindows()
    let window = windows.list[0]
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.move(.right))
    let dragged = CGRect(x: 500, y: 400, width: 640, height: 480)
    windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: dragged)
    controller.handle(.undo)
    #expect(windows.list[0].frame == window.frame)
    controller.handle(.redo)
    #expect(windows.list[0].frame == dragged)
}

@Test @MainActor func draggingBetweenIdenticalStepsStartsANewUndoChange() {
    let windows = FakeWindows()
    let original = windows.list[0]
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.move(.right))
    let dragged = original.frame.offsetBy(dx: 200, dy: 75)
    windows.list[0] = WindowInfo(id: original.id, name: original.name, frame: dragged)
    controller.handle(.move(.right))
    controller.handle(.move(.right))
    controller.handle(.undo)
    #expect(windows.list[0].frame == dragged)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original.frame)
}

@Test @MainActor func repeatedStepsUseTheFrameAcceptedByTheApplication() {
    let windows = FakeWindows()
    let original = windows.list[0].frame
    windows.constrain = { $0.offsetBy(dx: -2, dy: 0) }
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.move(.right))
    controller.handle(.move(.right))
    #expect(windows.list[0].frame == original.offsetBy(dx: 36, dy: 0))
    windows.constrain = nil
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
}

@Test @MainActor func constrainedNoOpPreservesUndoAndRedo() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0].frame
    windows.constrain = { requested in
        CGRect(origin: requested.origin, size: CGSize(width: max(original.width, requested.width), height: requested.height))
    }
    controller.handle(.enter)
    controller.handle(.move(.right))
    controller.handle(.resize(.left, .topLeft))
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    controller.handle(.resize(.left, .topLeft))
    controller.handle(.redo)
    #expect(windows.list[0].frame == original.offsetBy(dx: 20, dy: 0))
}

@Test @MainActor func failedDeferredUndoRemainsRetryableAndRepeatedStepsUndoTogether() throws {
    let windows = FakeWindows()
    windows.defersAnimation = true
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let window = windows.list[0]
    controller.handle(.enter)
    controller.handle(.move(.right))
    controller.handle(.move(.right))
    controller.handle(.undo) // Lands the held run, then starts its undo.
    #expect(windows.list[0].frame == window.frame.offsetBy(dx: 40, dy: 0))
    windows.frameFailure = .accessibility(-25204)
    controller.handle(.quickSwitch) // Force the failing glide to finish.
    #expect(ui.errors.last as? WindowFailure == windows.frameFailure)
    windows.frameFailure = nil
    controller.handle(.undo)
    _ = try windows.finishFrameChange(of: window.id)
    #expect(windows.list[0].frame == window.frame)
    controller.handle(.redo)
    _ = try windows.finishFrameChange(of: window.id)
    #expect(windows.list[0].frame == window.frame.offsetBy(dx: 40, dy: 0))
}

@Test @MainActor func deferredUndoKeepsAnotherWindowsInterleavedChange() throws {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let first = windows.list[0], second = windows.list[1]
    controller.handle(.enter)
    controller.handle(.move(.right))
    windows.defersAnimation = true
    controller.handle(.undo)
    windows.list.swapAt(0, 1)
    controller.handle(.move(.down))
    _ = try windows.finishFrameChange(of: second.id)
    _ = try windows.finishFrameChange(of: first.id)
    controller.handle(.undo)
    _ = try windows.finishFrameChange(of: second.id)
    #expect(windows.list[0].frame == second.frame)
}

@Test @MainActor func interruptedMoveWithAnObservablePartialWriteCanBeUndone() throws {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0]
    windows.defersAnimation = true
    controller.handle(.enter)
    controller.handle(.move(.right))
    windows.list[0] = WindowInfo(id: original.id, name: original.name, frame: original.frame.offsetBy(dx: 7, dy: 0))
    windows.frameFailure = .accessibility(-25204)
    controller.handle(.quickSwitch)
    windows.frameFailure = nil
    controller.handle(.undo)
    _ = try windows.finishFrameChange(of: original.id)
    #expect(windows.list[0].frame == original.frame)
}

@Test @MainActor func stepsThatChangeNothingAreNotUndone() {
    let windows = FakeWindows()
    let window = windows.list[0]
    func place(_ frame: CGRect) { windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: frame) }
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.move(.right))
    // The top edge already touches the menu bar, so this resize changes nothing.
    let atMenuBar = CGRect(x: 20, y: 25, width: 400, height: 300)
    place(atMenuBar)
    controller.handle(.resize(.up, .bottomRight))
    #expect(windows.list[0].frame == atMenuBar)
    // Once the window moves away, the same resize is a change of its own.
    let lowered = atMenuBar.offsetBy(dx: 0, dy: 100)
    place(lowered)
    controller.handle(.resize(.up, .bottomRight))
    controller.handle(.undo)
    #expect(windows.list[0].frame == lowered)
    controller.handle(.undo)
    #expect(windows.list[0].frame == window.frame)
}

@Test func historyKeepsTheLatestChangesOfRecentlyUsedWindows() {
    var history = UndoHistory(depth: 2, windowLimit: 2)
    let ids = (0..<3).map { _ in UUID() }
    let frames = (0..<4).map { CGRect(x: $0 * 10, y: 0, width: 100, height: 100) }
    for frame in frames.prefix(3) { history.record(frame, canGlide: true, for: ids[0]) }
    #expect(history.travel(.undo, count: 9, for: ids[0], from: frames[3])
            == UndoHistory.Entry(frame: frames[1], canGlide: true))
    #expect(history.travel(.undo, count: 1, for: ids[0], from: frames[1]) == nil)
    #expect(history.travel(.redo, count: 9, for: ids[0], from: frames[1])?.frame == frames[3])
    // A third window forgets the least recently used one.
    history.record(frames[0], canGlide: false, for: ids[1])
    #expect(history.travel(.undo, count: 1, for: ids[0], from: frames[3])?.frame == frames[2])
    history.record(frames[0], canGlide: true, for: ids[2])
    #expect(history.travel(.undo, count: 1, for: ids[1], from: frames[1]) == nil)
    #expect(history.travel(.undo, count: 1, for: ids[0], from: frames[2])?.frame == frames[1])
}

@Test func placementsSnapTileAndCenterWithinTheUsableDisplay() {
    // An odd-sized display whose center falls between whole points.
    let bounds = CGRect(x: 1920, y: 25, width: 1435, height: 875)
    let frame = CGRect(x: 2000, y: 100, width: 400, height: 300)
    func place(_ placement: Placement, _ window: CGRect = frame) -> CGRect {
        WindowGeometry.place(placement, frame: window, within: bounds)
    }
    #expect(place(.edge(.left)) == CGRect(x: 1920, y: 100, width: 400, height: 300))
    #expect(place(.edge(.right)) == CGRect(x: 2955, y: 100, width: 400, height: 300))
    #expect(place(.edge(.up)) == CGRect(x: 2000, y: 25, width: 400, height: 300))
    #expect(place(.edge(.down)) == CGRect(x: 2000, y: 600, width: 400, height: 300))
    #expect(place(.center) == CGRect(x: 2438, y: 313, width: 400, height: 300))
    // Halves meet at a whole point without a gap or an overlap.
    let left = place(.half(.left)), right = place(.half(.right))
    #expect(left == CGRect(x: 1920, y: 25, width: 717, height: 875))
    #expect(left.maxX == right.minX && left.union(right) == bounds)
    let top = place(.half(.up)), bottom = place(.half(.down))
    #expect(top == CGRect(x: 1920, y: 25, width: 1435, height: 437))
    #expect(top.maxY == bottom.minY && top.union(bottom) == bounds)
    #expect(place(.fill) == bounds)
    // Snaps keep the size of a window larger than the display.
    let large = CGRect(x: 0, y: 0, width: 2000, height: 1000)
    #expect(place(.edge(.right), large) == CGRect(x: 1355, y: 0, width: 2000, height: 1000))
    #expect(place(.center, large).size == large.size)
}

@Test @MainActor func zeroSnapsUnlessItContinuesACount() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let window = windows.list[0]
    windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: CGRect(x: 300, y: 100, width: 400, height: 300))
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    for command in [Command.digit(1), .digit(0), .move(.down)] { controller.handle(command) }
    #expect(windows.list[0].frame == CGRect(x: 300, y: 300, width: 400, height: 300))
    controller.handle(.digit(0))
    #expect(windows.list[0].frame == CGRect(x: 0, y: 300, width: 400, height: 300))
    // Numbered selection still ignores 0.
    let applied = windows.frames.count
    controller.handle(.quickSwitch)
    controller.handle(.digit(0))
    #expect(windows.frames.count == applied)
    #expect(controller.mode == .quickSwitch)
    #expect(ui.guides.count == 9)
    #expect(ui.errors.isEmpty)
}

@Test @MainActor func twoKeyCommandsCompleteOrCancelWithoutMovingTheWindow() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    func press(_ commands: Command...) { commands.forEach(controller.handle) }
    func expectUnchanged(_ commands: Command..., sourceLocation: SourceLocation = #_sourceLocation) {
        let applied = windows.frames.count
        commands.forEach(controller.handle)
        #expect(windows.frames.count == applied, sourceLocation: sourceLocation)
    }
    controller.handle(.enter)
    press(.sequence(.g), .sequence(.g))
    #expect(windows.list[0].frame == CGRect(x: 0, y: 25, width: 400, height: 300))
    press(.sequence(.z), .sequence(.z))
    #expect(windows.list[0].frame == CGRect(x: 760, y: 375, width: 400, height: 300))
    // Any other second key drops both keys, and the next key acts normally.
    expectUnchanged(.sequence(.g), .move(.down))
    expectUnchanged(.sequence(.g), .digit(0))
    press(.move(.down))
    #expect(windows.list[0].frame == CGRect(x: 760, y: 395, width: 400, height: 300))
    expectUnchanged(.sequence(.z), .sequence(.g), .sequence(.only))
    expectUnchanged(.sequence(.window), .move(.down))
    expectUnchanged(.sequence(.window), .resize(.left, .topLeft))
    expectUnchanged(.sequence(.window), .sequence(.window), .sequence(.only))
    // A count before a placement is dropped.
    press(.digit(3), .sequence(.g), .sequence(.g), .move(.down))
    #expect(windows.list[0].frame == CGRect(x: 760, y: 45, width: 400, height: 300))
    // A first key leaves numbered selection and still waits for its second.
    press(.quickSwitch, .sequence(.g))
    #expect(controller.mode == .command)
    #expect(ui.guides.isEmpty)
    press(.sequence(.g))
    #expect(windows.list[0].frame == CGRect(x: 760, y: 25, width: 400, height: 300))
    press(.move(.down))
    // Enter and Escape cancel a waiting key, so the next G begins a new command.
    expectUnchanged(.sequence(.g), .enter, .sequence(.g), .move(.down))
    press(.sequence(.g), .escape)
    #expect(controller.mode == .normal)
    expectUnchanged(.sequence(.g), .place(.edge(.right)))
    expectUnchanged(.enter, .sequence(.g), .move(.down))
    #expect(ui.errors.isEmpty)
}

@Test(arguments: [SequenceKey.g, .z, .window])
@MainActor func unboundInputCancelsPendingSequencesAndTheirCounts(_ key: SequenceKey) {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.digit(3))
    controller.handle(.sequence(key))
    controller.handleUnboundInput()
    controller.handle(.move(.right))
    #expect(windows.frames == [original.offsetBy(dx: 20, dy: 0)])
    #expect(controller.mode == .command)
}

@Test @MainActor func unboundInputSeparatesRepeatedSequenceKeys() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    controller.handle(.enter)
    controller.handle(.sequence(.g))
    controller.handleUnboundInput() // g, b, g must not become gg.
    controller.handle(.sequence(.g))
    #expect(windows.frames.isEmpty)
    controller.handle(.sequence(.g)) // The new pair still completes normally.
    #expect(windows.frames.count == 1)
    #expect(windows.frames[0].minY == windows.visibleScreens[0].minY)
}

@Test(arguments: [SequenceKey.g, .z, .window, .only])
@MainActor func sequenceKeysDiscardCountsBeforeGlobalCommands(_ key: SequenceKey) {
    let windows = FakeWindows(), ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let initial = windows.list[0].frame
    controller.handle(.enter)
    controller.handle(.digit(3))
    controller.handle(.sequence(key))
    controller.handle(.toggleDimming)
    controller.handle(.move(.right))
    #expect(ui.dimToggles == 1)
    #expect(windows.frames == [initial.offsetBy(dx: 20, dy: 0)])
}

@Test @MainActor func tilingFillsHalvesAndTheDisplayAndRepeatsAsNoOps() {
    let windows = FakeWindows()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation())
    let original = windows.list[0].frame
    // Control–W, then Shift–H/J/K/L, which otherwise resize from the bottom-right corner.
    func tile(_ direction: Direction) {
        controller.handle(.sequence(.window))
        controller.handle(.resize(direction, .bottomRight))
    }
    controller.handle(.enter)
    tile(.left)
    let leftHalf = CGRect(x: 0, y: 25, width: 960, height: 1000)
    #expect(windows.list[0].frame == leftHalf)
    // Tiling a tiled window again sets the same frame and is not a change.
    tile(.left)
    #expect(windows.list[0].frame == leftHalf)
    controller.handle(.undo)
    #expect(windows.list[0].frame == original)
    controller.handle(.redo)
    let halves: [(Direction, CGRect)] = [
        (.right, CGRect(x: 960, y: 25, width: 960, height: 1000)),
        (.up, CGRect(x: 0, y: 25, width: 1920, height: 500)),
        (.down, CGRect(x: 0, y: 525, width: 1920, height: 500)),
    ]
    for (direction, half) in halves {
        tile(direction)
        #expect(windows.list[0].frame == half)
    }
    controller.handle(.sequence(.window))
    controller.handle(.sequence(.only))
    #expect(windows.list[0].frame == windows.visibleScreens[0])
    for expected in halves.reversed().map(\.1) + [leftHalf, original] {
        controller.handle(.undo)
        #expect(windows.list[0].frame == expected)
    }
}

@Test @MainActor func placementsUseTheDisplayHoldingMostOfTheWindowAndRecoverStrays() {
    let windows = FakeWindows()
    windows.visibleScreens.append(CGRect(x: 1920, y: 0, width: 1440, height: 900))
    let ui = FakePresentation()
    let window = windows.list[0]
    func place(_ frame: CGRect) { windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: frame) }
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    place(CGRect(x: 2000, y: 100, width: 400, height: 300))
    controller.handle(.place(.edge(.right)))
    #expect(windows.list[0].frame == CGRect(x: 2960, y: 100, width: 400, height: 300))
    // Windows mostly or entirely off screen return to the nearest display.
    let centered = CGRect(x: 760, y: 375, width: 400, height: 300)
    for stray in [CGRect(x: -350, y: 100, width: 400, height: 300), CGRect(x: -1000, y: 100, width: 400, height: 300)] {
        place(stray)
        controller.handle(.sequence(.z))
        controller.handle(.sequence(.z))
        #expect(windows.list[0].frame == centered)
    }
    // Without a display there is nowhere to place the window.
    windows.visibleScreens = []
    let applied = windows.frames.count
    controller.handle(.digit(0))
    #expect(windows.frames.count == applied)
    #expect(ui.errors.isEmpty)
}

@Test @MainActor func placementsGlideLikeStepsAndUndoOneAtATime() {
    let windows = FakeWindows()
    let window = windows.list[0]
    let start = CGRect(x: 300, y: 100, width: 400, height: 300)
    windows.list[0] = WindowInfo(id: window.id, name: window.name, frame: start)
    var settings = WindowPreferences()
    let controller = CommandCoordinator(windows: windows, presentation: FakePresentation(), preferences: { settings })
    controller.handle(.enter)
    for _ in 0..<3 { controller.handle(.move(.right)) }
    let slid = windows.list[0].frame
    controller.handle(.digit(0))
    let snapped = windows.list[0].frame
    controller.handle(.sequence(.g))
    controller.handle(.sequence(.g))
    #expect(windows.list[0].frame == CGRect(x: 0, y: 25, width: 400, height: 300))
    for expected in [snapped, slid, start] {
        controller.handle(.undo)
        #expect(windows.list[0].frame == expected)
    }
    // A held resize joins neither the tiling that uses its key nor the resize after it.
    controller.handle(.resize(.right, .bottomRight))
    controller.handle(.resize(.right, .bottomRight))
    let shrunk = windows.list[0].frame
    controller.handle(.sequence(.window))
    controller.handle(.resize(.right, .bottomRight))
    let rightHalf = windows.list[0].frame
    controller.handle(.resize(.right, .bottomRight))
    controller.handle(.resize(.right, .bottomRight))
    #expect(windows.list[0].frame == CGRect(x: 1000, y: 25, width: 920, height: 1000))
    for expected in [rightHalf, shrunk, start] {
        controller.handle(.undo)
        #expect(windows.list[0].frame == expected)
    }
    #expect(windows.animations.allSatisfy { $0 })
    settings = WindowPreferences(animatesSteps: false)
    controller.handle(.sequence(.z))
    controller.handle(.sequence(.z))
    controller.handle(.undo)
    #expect(windows.list[0].frame == start)
    #expect(windows.animations.suffix(2) == [false, false])
}

private func glide(from start: CGRect, to target: CGRect, retargets: [Int: CGRect] = [:]) -> [CGRect] {
    var motion = FrameMotion(from: start, to: target, smoothTime: 1.0 / 30)
    var frames: [CGRect] = []
    while (!motion.isFinished || retargets.keys.contains(where: { $0 >= frames.count })) && frames.count < 600 {
        if let next = retargets[frames.count] { motion.retarget(next) }
        frames.append(motion.advance(by: 1.0 / 60))
    }
    return frames
}

@Test func aStepGlidesIntoPlaceWithoutPassingIt() {
    let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    let moved = start.offsetBy(dx: 20, dy: 0)
    let frames = glide(from: start, to: moved)
    #expect((4...8).contains(frames.count))
    #expect(frames.last == moved)
    #expect(frames.allSatisfy { $0.size == start.size && $0.minX <= moved.minX })
    #expect(zip(frames.dropFirst(), frames).allSatisfy { $0.minX > $1.minX })
    // Resizing moves only the free edges; the anchored corner stays exact on every frame.
    let shift = WindowGeometry.apply(.left, to: start, count: 2, anchor: .bottomRight)
    let shiftFrames = glide(from: start, to: shift)
    #expect(shiftFrames.last == shift)
    #expect(shiftFrames.allSatisfy { $0.maxX == start.maxX && $0.maxY == start.maxY && $0.minY == start.minY })
    let option = WindowGeometry.apply(.down, to: start, anchor: .topLeft)
    #expect(glide(from: start, to: option).allSatisfy { $0.origin == start.origin && $0.width == start.width })
    // A fractional frame still moves without changing size.
    let fractional = CGRect(x: 100.5, y: 0, width: 600.25, height: 300)
    #expect(glide(from: fractional, to: fractional.offsetBy(dx: 20, dy: 0)).allSatisfy { $0.size == fractional.size })
}

@Test func heldStepsBlendIntoSteadyMotionAndStopOnTheLastStep() {
    // Key repeats every other 60 Hz frame, 20 points each: 600 points per second.
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let retargets = Dictionary(uniqueKeysWithValues: (1..<20).map { ($0 * 2, start.offsetBy(dx: CGFloat($0 + 1) * 20, dy: 0)) })
    let frames = glide(from: start, to: start.offsetBy(dx: 20, dy: 0), retargets: retargets)
    let steps = zip(frames.dropFirst(), frames).map { $0.minX - $1.minX }
    #expect(frames.last?.minX == 400)
    #expect(steps.allSatisfy { $0 > 0 })
    #expect(steps[4..<36].allSatisfy { (9...11).contains($0) })
    #expect(frames.count < 50)
}

@Test func largeCountsCannotLeaveAGlideRunningBetweenRepresentablePoints() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let target = WindowGeometry.apply(.right, to: start, count: 999_999_999_999_999)
    for frequency in [60.0, 120, 240] {
        var motion = FrameMotion(from: start, to: target, smoothTime: 0.05)
        for _ in 0..<600 where !motion.isFinished { _ = motion.advance(by: 1 / frequency) }
        #expect(motion.isFinished)
    }
}

@Test func stalledOrRedirectedGlidesStillEndExactly() {
    let start = CGRect(x: 0, y: 0, width: 400, height: 300)
    let far = start.offsetBy(dx: 100, dy: 0)
    var motion = FrameMotion(from: start, to: far, smoothTime: 1.0 / 30)
    #expect(motion.advance(by: 1) == far)
    #expect(motion.isFinished)
    let reversed = glide(from: start, to: far, retargets: [2: start])
    #expect(reversed.last == start)
    #expect(reversed.allSatisfy { (0...100).contains($0.minX) })
    // A fast glide whose destination moves just ahead stops there instead of sailing past it.
    let near = start.offsetBy(dx: 70, dy: 0)
    let redirected = glide(from: start, to: start.offsetBy(dx: 240, dy: 0), retargets: [1: near])
    #expect(redirected.last == near)
    #expect(redirected.allSatisfy { $0.minX <= near.minX })
}

@MainActor
private final class FakeWindows: WindowControlling {
    var list = (0..<12).map { index in
        WindowInfo(id: UUID(), name: index.isMultiple(of: 2) ? "Terminal" : "Finder",
                   frame: CGRect(x: index * 100, y: 100, width: 400, height: 300), isFocused: index == 0)
    }
    var failure: WindowFailure?
    var focusedWindowFailure: WindowFailure?
    var focusFailures: [UUID: WindowFailure] = [:]
    var focused: [UUID] = []
    var frames: [CGRect] = []
    var animations: [Bool] = []
    var pointerMoves = 0
    var screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]
    var visibleScreens = [CGRect(x: 0, y: 25, width: 1920, height: 1000)]
    var frameFailure: WindowFailure?
    var constrain: ((CGRect) -> CGRect)?
    var defersAnimation = false
    private var pending: [UUID: (frame: CGRect, completion: @MainActor (FrameChange) -> Void)] = [:]

    func check() throws { if let failure { throw failure } }
    func windows() throws -> [WindowInfo] {
        try check()
        for id in Array(pending.keys) { _ = try finishFrameChange(of: id) }
        return list
    }
    func retainWindows(_ ids: Set<UUID>) {}
    func isWindowAlive(_ id: UUID) throws -> Bool { try check(); return list.contains { $0.id == id } }
    func focusedWindow() throws -> WindowInfo {
        try check()
        if let focusedWindowFailure { throw focusedWindowFailure }
        guard let window = list.first else { throw WindowFailure.noFocusedWindow }
        if let glide = pending[window.id] {
            return WindowInfo(id: window.id, name: window.name, frame: glide.frame, isFocused: window.isFocused)
        }
        return window
    }
    func focus(_ id: UUID, movePointer: Bool) throws {
        try check()
        if let failure = focusFailures[id] { throw failure }
        guard list.contains(where: { $0.id == id }) else { throw WindowFailure.unavailableWindow }
        focused.append(id)
        if movePointer { pointerMoves += 1 }
    }
    func setFrame(_ frame: CGRect, of id: UUID, animated: Bool, anchor: ResizeAnchor?,
                  completion: @escaping @MainActor (FrameChange) -> Void) throws {
        try check()
        if let frameFailure { throw frameFailure }
        frames.append(frame)
        animations.append(animated)
        if defersAnimation && animated {
            pending[id] = (frame, completion)
        } else {
            completion(.applied(apply(frame, to: id)))
        }
    }
    func finishFrameChange(of id: UUID) throws -> CGRect? {
        guard let glide = pending.removeValue(forKey: id) else { return nil }
        if let frameFailure {
            if let observed = list.first(where: { $0.id == id }) { glide.completion(.interrupted(observed.frame)) }
            throw frameFailure
        }
        let actual = apply(glide.frame, to: id)
        glide.completion(.applied(actual))
        return actual
    }
    private func apply(_ requested: CGRect, to id: UUID) -> CGRect {
        let frame = constrain?(requested) ?? requested
        if let index = list.firstIndex(where: { $0.id == id }) {
            let window = list[index]
            list[index] = WindowInfo(id: id, name: window.name, frame: frame, isFocused: window.isFocused)
        }
        return frame
    }
    func screenFrames() -> [CGRect] { screens }
    func visibleScreenFrames() -> [CGRect] { visibleScreens }
}

@MainActor
private final class FakePresentation: CommandPresenting {
    var modes: [Mode] = []
    var guides: [WindowInfo] = []
    var searchVisible = false
    var launcherVisible = false
    var launcherShows = 0
    var launcherHides = 0
    var errors: [any Error] = []
    var didQuit = false
    var dimToggles = 0
    func setMode(_ mode: Mode) { modes.append(mode) }
    func showGuides(_ windows: [WindowInfo]) { guides = windows }
    func hideGuides() { guides = [] }
    func showSearch() { searchVisible = true }
    func hideSearch() { searchVisible = false }
    func showLauncher() { launcherVisible = true; launcherShows += 1 }
    func hideLauncher() { launcherVisible = false; launcherHides += 1 }
    func showSettings() {}
    func toggleDimming() { dimToggles += 1 }
    func showNotice(_ text: String, near frame: CGRect?) {}
    func flashWindow(_ frame: CGRect) {}
    func showFailure(_ error: any Error) { errors.append(error) }
    func quit() { didQuit = true }
}

@Test @MainActor func modesDoNotDuplicateEntryAndReleaseModalInput() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.move(.left))
    #expect(windows.frames.isEmpty)
    controller.handle(.enter)
    controller.handle(.digit(1))
    controller.handle(.enter)
    controller.handle(.digit(2))
    controller.handle(.move(.right))
    #expect(windows.frames.first?.minX == 240)
    #expect(ui.modes == [.command])
    controller.handle(.escape)
    controller.handle(.move(.right))
    #expect(windows.frames.count == 1)
    #expect(controller.mode == .normal)
}

@Test @MainActor func quickSwitchSelectsTheLastPartialPageAndWraps() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    #expect(ui.guides.count == 9)
    controller.handle(.quickSwitch)
    #expect(ui.guides.map(\.id) == windows.list.suffix(3).map(\.id))
    controller.handle(.digit(0))
    controller.handle(.digit(9))
    #expect(windows.focused.isEmpty)
    controller.handle(.digit(3))
    #expect(windows.focused == [windows.list[11].id])
    #expect(windows.pointerMoves == 1)
    #expect(controller.mode == .normal)
    #expect(ui.guides.isEmpty)
    controller.handle(.enter)
    for _ in 0..<3 { controller.handle(.quickSwitch) }
    #expect(ui.guides.first?.id == windows.list[0].id)
}

@Test @MainActor func closingANumberedWindowDismissesOnlyTheAffectedPage() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    controller.handle(.quickSwitch)
    controller.windowClosed(windows.list.removeFirst().id)
    #expect(controller.mode == .quickSwitch)
    #expect(ui.guides.count == 3)
    controller.windowClosed(windows.list.removeLast().id)
    #expect(controller.mode == .normal)
    #expect(ui.guides.isEmpty)
    controller.handle(.digit(3))
    #expect(windows.focused.isEmpty)
    #expect(ui.errors.isEmpty)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    #expect(ui.guides.first?.id == windows.list.first?.id)
}

@Test @MainActor func desktopChangesCancelNumberedSelectionWithoutInterruptingOtherModes() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    controller.cancelNumberedSelection()
    #expect(controller.mode == .normal)
    #expect(ui.guides.isEmpty)
    controller.handle(.enter)
    controller.handle(.search)
    controller.cancelNumberedSelection()
    #expect(controller.mode == .search)
    #expect(ui.searchVisible)
}

@MainActor
private final class NumberSelectionTimer {
    private var deadlines: [(signal: AsyncStream<Void>.Continuation, task: Task<Void, Never>)] = []

    var isEmpty: Bool { deadlines.isEmpty }

    func schedule(_ delay: Duration, _ dismiss: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        #expect(delay == .seconds(3))
        let (stream, signal) = AsyncStream<Void>.makeStream()
        let task = Task { @MainActor in
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
            // Deliver even a cancelled timer, as if cancellation raced with waking up.
            dismiss()
        }
        deadlines.append((signal, task))
        return task
    }

    func fireNext(cancelled: Bool) async throws {
        let deadline = try #require(deadlines.first)
        deadlines.removeFirst()
        #expect(deadline.task.isCancelled == cancelled)
        deadline.signal.finish()
        await deadline.task.value
    }
}

@Test @MainActor func idleNumberSelectionExitsAndClearsThePageWithoutFocusing() async throws {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let timer = NumberSelectionTimer()
    controller.scheduleDismissal = timer.schedule
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    controller.handle(.quickSwitch)
    try await timer.fireNext(cancelled: true)
    #expect(controller.mode == .quickSwitch)
    try await timer.fireNext(cancelled: false)
    #expect(controller.mode == .normal)
    #expect(ui.modes.last == .normal)
    #expect(ui.guides.isEmpty && windows.focused.isEmpty)
    controller.handle(.digit(1))
    #expect(windows.focused.isEmpty)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    #expect(ui.guides.first?.id == windows.list.first?.id)
    controller.handle(.escape)
    try await timer.fireNext(cancelled: true)
    #expect(timer.isEmpty)
}

@Test(arguments: ["page", "unavailableDigit", "unboundKey", "reenter"])
@MainActor func inputRestartsTheNumberSelectionTimeout(_ input: String) async throws {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let timer = NumberSelectionTimer()
    controller.scheduleDismissal = timer.schedule
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    switch input {
    case "page": controller.handle(.quickSwitch)
    case "unavailableDigit": controller.handle(.digit(0))
    case "unboundKey": controller.handleUnboundInput()
    default:
        controller.handle(.escape)
        controller.handle(.enter)
        controller.handle(.quickSwitch)
    }
    try await timer.fireNext(cancelled: true)
    #expect(controller.mode == .quickSwitch)
    #expect(!ui.guides.isEmpty)
    try await timer.fireNext(cancelled: false)
    #expect(controller.mode == .normal)
    #expect(ui.guides.isEmpty)
    #expect(timer.isEmpty)
}

@Test(arguments: ["search", "settings", "command", "select", "launcher"])
@MainActor func numberSelectionTimeoutDoesNotCancelSubsequentModes(_ next: String) async throws {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let timer = NumberSelectionTimer()
    controller.scheduleDismissal = timer.schedule
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    let expected: Mode
    switch next {
    case "search":
        controller.handle(.search)
        expected = .search
    case "settings":
        controller.setSettingsActive(true)
        expected = .settings
    case "command":
        controller.handle(.move(.right))
        expected = .command
    case "launcher":
        controller.handle(.launcher)
        expected = .launcher
    default:
        controller.handle(.digit(1))
        controller.handle(.enter)
        expected = .command
    }
    controller.handleUnboundInput() // Activity outside numbered selection must not start a timer.
    try await timer.fireNext(cancelled: true)
    #expect(timer.isEmpty)
    #expect(controller.mode == expected)
    #expect(ui.guides.isEmpty)
    #expect(ui.searchVisible == (next == "search"))
    #expect(ui.launcherVisible == (next == "launcher"))
}

@Test @MainActor func launcherOpensFromNormalAndCommandAndTogglesClosed() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.launcher)
    #expect(controller.mode == .launcher)
    #expect(ui.modes.last == .launcher)
    #expect(ui.launcherVisible)
    #expect(ui.launcherShows == 1)
    controller.handle(.launcher)
    #expect(controller.mode == .normal)
    #expect(!ui.launcherVisible)
    #expect(ui.launcherHides == 1)
    controller.handle(.enter)
    controller.handle(.launcher)
    #expect(controller.mode == .launcher)
    controller.finishLauncher()
    #expect(controller.mode == .normal) // Launching something ends command mode too.
    #expect(ui.launcherShows == 2)
    #expect(ui.launcherHides == 2)
    controller.finishLauncher()
    #expect(ui.launcherHides == 2)
    #expect(ui.modes.filter { $0 == .normal }.count == 2)
}

@Test @MainActor func launcherCancelsNumberedSelectionAndIgnoresModalCommands() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    #expect(ui.guides.count == 9)
    controller.handle(.launcher)
    #expect(controller.mode == .launcher)
    #expect(ui.guides.isEmpty)
    for command in [Command.move(.left), .cycle(1), .cycleMarked(1), .enter, .digit(1), .quickSwitch] {
        controller.handle(command)
    }
    #expect(windows.frames.isEmpty)
    #expect(windows.focused.isEmpty)
    #expect(ui.guides.isEmpty)
    #expect(controller.mode == .launcher)
    #expect(ui.launcherShows == 1)
    controller.handle(.escape)
    #expect(controller.mode == .normal)
    #expect(ui.launcherHides == 1)
    #expect(!ui.launcherVisible)
}

@Test @MainActor func launcherIsIgnoredDuringSearchAndSettingsAndSettingsCancelsIt() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.search)
    controller.handle(.launcher)
    #expect(controller.mode == .search)
    #expect(ui.launcherShows == 0)
    controller.finishSearch(nil)
    controller.setSettingsActive(true)
    controller.handle(.launcher)
    #expect(controller.mode == .settings)
    #expect(ui.launcherShows == 0)
    controller.setSettingsActive(false)
    controller.handle(.launcher)
    #expect(controller.mode == .launcher)
    controller.setSettingsActive(true)
    #expect(controller.mode == .settings)
    #expect(ui.launcherHides == 1)
    #expect(!ui.launcherVisible)
    controller.finishLauncher()
    #expect(controller.mode == .settings)
    #expect(ui.launcherHides == 1)
}

@Test @MainActor func dimmingTogglesInEveryModeWithoutChangingMode() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let entries: [(mode: Mode, enter: @MainActor () -> Void, leave: @MainActor () -> Void)] = [
        (.normal, {}, {}),
        (.command, { controller.handle(.enter) }, { controller.handle(.escape) }),
        (.quickSwitch, { controller.handle(.enter); controller.handle(.quickSwitch) }, { controller.handle(.escape) }),
        // Cancelling search returns to command mode and restores focus; the toggle itself must not.
        (.search, { controller.handle(.enter); controller.handle(.search) }, { controller.finishSearch(nil); controller.handle(.escape) }),
        (.settings, { controller.setSettingsActive(true) }, { controller.setSettingsActive(false) }),
        (.launcher, { controller.handle(.launcher) }, { controller.handle(.escape) }),
    ]
    var toggles = 0
    for entry in entries {
        entry.enter()
        #expect(controller.mode == entry.mode)
        let modeChanges = ui.modes.count
        let guides = ui.guides.count
        let focuses = windows.focused.count
        controller.handle(.toggleDimming)
        toggles += 1
        #expect(ui.dimToggles == toggles, "\(entry.mode)")
        #expect(controller.mode == entry.mode, "\(entry.mode)")
        #expect(ui.modes.count == modeChanges, "\(entry.mode)")
        #expect(ui.guides.count == guides, "\(entry.mode)")
        #expect(windows.focused.count == focuses, "\(entry.mode)")
        #expect(windows.frames.isEmpty, "\(entry.mode)")
        entry.leave()
        #expect(controller.mode == .normal, "\(entry.mode)")
    }
    #expect(ui.errors.isEmpty)
    // Like any command, the toggle settles a pending two-key sequence without completing it.
    controller.handle(.enter)
    controller.handle(.sequence(.g))
    controller.handle(.toggleDimming)
    controller.handle(.sequence(.g))
    #expect(windows.frames.isEmpty)
    #expect(ui.dimToggles == toggles + 1)
    controller.handle(.escape)
}

@Test @MainActor func numberSelectionTimerDoesNotRetainItsCoordinator() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    var controller: CommandCoordinator? = CommandCoordinator(windows: windows, presentation: ui)
    weak let weakController = controller
    controller?.handle(.enter)
    controller?.handle(.quickSwitch)
    controller = nil
    #expect(weakController == nil)
}

@Test @MainActor func emptyAndDisappearingWindowsAreSafe() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    windows.list = []
    controller.handle(.cycle(1))
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    controller.handle(.digit(1))
    controller.handle(.move(.left))
    #expect(ui.errors.last as? WindowFailure == .noFocusedWindow)
    #expect(windows.focused.isEmpty)
}

@Test @MainActor func searchCancelRestoresFocusAndRepeatedQueriesStillExecute() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.search)
    #expect(ui.searchVisible)
    controller.handle(.cycle(1))
    #expect(windows.focused.isEmpty)
    controller.finishSearch(nil)
    #expect(windows.focused == [windows.list[0].id])
    #expect(!ui.searchVisible)
    for _ in 0..<2 {
        controller.handle(.search)
        controller.finishSearch("terminal")
    }
    #expect(windows.focused.filter { $0 == windows.list[2].id }.count == 2)
    controller.handle(.repeatSearch(-1))
    #expect(windows.focused.last == windows.list[10].id)
}

@Test(arguments: [WindowFailure.permissionDenied, .unavailableWindow, .unsupportedOperation, .accessibility(-25204)])
@MainActor func failuresDoNotLeaveStaleGuides(_ failure: WindowFailure) {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    windows.failure = failure
    controller.handle(.digit(1))
    #expect(ui.guides.isEmpty)
    #expect(controller.mode == .normal)
    #expect(ui.errors.last as? WindowFailure == failure)
}

@Test @MainActor func scanFailureClearsTheNumberSelectionState() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.quickSwitch)
    windows.failure = .accessibility(-25204)
    controller.handle(.quickSwitch)
    #expect(controller.mode == .command)
    #expect(ui.guides.isEmpty)
    controller.handle(.digit(1))
    #expect(windows.focused.isEmpty)
}

@Test @MainActor func noSearchMatchRestoresTheOriginalApplication() {
    let windows = FakeWindows()
    let ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    controller.handle(.enter)
    controller.handle(.search)
    controller.finishSearch("application that is not running")
    #expect(windows.focused == [windows.list[0].id])
    #expect(controller.mode == .command)
    #expect(!ui.searchVisible)
}

@Test @MainActor func searchCanSelectMatchesWhenTheOriginStopsResponding() {
    let windows = FakeWindows(), ui = FakePresentation()
    let controller = CommandCoordinator(windows: windows, presentation: ui)
    let origin = windows.list[0].id, firstFinder = windows.list[1].id
    controller.handle(.enter)
    controller.handle(.search)
    windows.focusFailures[origin] = .accessibility(-25204)
    controller.finishSearch("Finder")
    #expect(windows.focused == [firstFinder])
    controller.handle(.repeatSearch(-1))
    #expect(windows.focused.last == windows.list[11].id)
    windows.focusedWindowFailure = .accessibility(-25204)
    controller.handle(.search)
    #expect(ui.searchVisible)
    controller.finishSearch("Finder")
    #expect(windows.focused.last == firstFinder)
    #expect(ui.errors.isEmpty)
    windows.focusedWindowFailure = .permissionDenied
    controller.handle(.search)
    #expect(!ui.searchVisible && controller.mode == .normal)
    #expect(ui.errors.last as? WindowFailure == .permissionDenied)
}
