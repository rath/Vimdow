import Foundation
import CoreGraphics

public enum Mode: Equatable, Sendable {
    case normal, command, quickSwitch, search, settings, launcher
}

public enum Direction: CaseIterable, Sendable {
    case left, down, up, right
}

public enum ResizeAnchor: Sendable {
    case topLeft, bottomRight
}

/// Where an absolute placement puts the focused window on its display.
public enum Placement: Equatable, Sendable {
    /// Against one edge, keeping the size.
    case edge(Direction)
    /// Centered, keeping the size.
    case center
    /// Filling the half of the display on that side.
    case half(Direction)
    /// Filling the display.
    case fill
}

/// Keys that mean something only inside a two-key command: `g`, `z` and
/// Control–W begin one, and `o` completes Control–W.
public enum SequenceKey: Equatable, Sendable {
    case g, z, window, only
}

public enum Command: Sendable {
    case enter, escape, digit(Int), move(Direction), resize(Direction, ResizeAnchor), undo, redo
    case place(Placement), sequence(SequenceKey)
    case cycle(Int), quickSwitch, search, repeatSearch(Int), nextScreen, settings, quit
    case toggleMark, cycleMarked(Int), launcher, toggleDimming
}

public struct RepeatPrefix: Sendable {
    public private(set) var value: Int?

    public init() {}

    public mutating func append(_ digit: Int) {
        guard (0...9).contains(digit) else { return }
        let (shifted, overflow) = (value ?? 0).multipliedReportingOverflow(by: 10)
        let (next, additionOverflow) = shifted.addingReportingOverflow(digit)
        guard !overflow, !additionOverflow else { return }
        value = next
    }

    public mutating func take() -> Int {
        defer { value = nil }
        return max(1, value ?? 1)
    }

    public mutating func reset() { value = nil }
}

public struct WindowInfo: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let frame: CGRect
    public let isFocused: Bool

    public init(id: UUID, name: String, frame: CGRect, isFocused: Bool = false) {
        self.id = id
        self.name = name
        self.frame = frame
        self.isFocused = isFocused
    }
}

public enum WindowFailure: Error, Equatable, LocalizedError {
    case permissionDenied, noFocusedWindow, unavailableWindow, unsupportedOperation
    case accessibility(Int32)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: "Allow Vimdow in System Settings → Privacy & Security → Accessibility."
        case .noFocusedWindow: "There is no focused window to control."
        case .unavailableWindow: "The window is no longer available."
        case .unsupportedOperation: "This window does not support the requested operation."
        case .accessibility(let code): "The application could not respond to the window operation (AX error \(code))."
        }
    }
}

@MainActor
public protocol WindowControlling: AnyObject {
    func windows() throws -> [WindowInfo]
    func focusedWindow() throws -> WindowInfo
    func focus(_ id: UUID, movePointer: Bool) throws
    /// Keep these identities even while their windows are off screen.
    func retainWindows(_ ids: Set<UUID>)
    /// False only for a closed window or terminated app. Temporary AX failures throw.
    func isWindowAlive(_ id: UUID) throws -> Bool
    /// Animated changes return immediately. Until the window arrives,
    /// `focusedWindow()` reports the destination so that repeated steps add up.
    /// Reports the frame the application actually accepted, including observable partial writes.
    /// Retargeting a glide replaces its pending completion.
    func setFrame(_ frame: CGRect, of id: UUID, animated: Bool, anchor: ResizeAnchor?,
                  completion: @escaping @MainActor (FrameChange) -> Void) throws
    /// Lands an in-flight change before an independent command uses its geometry.
    func finishFrameChange(of id: UUID) throws -> CGRect?
    func screenFrames() -> [CGRect]
    /// Display areas outside the menu bar and Dock, in window-frame coordinates.
    func visibleScreenFrames() -> [CGRect]
}

public enum FrameChange: Sendable {
    case applied(CGRect)
    case interrupted(CGRect)

    public var frame: CGRect {
        switch self {
        case .applied(let frame), .interrupted(let frame): frame
        }
    }
}

@MainActor
public protocol CommandPresenting: AnyObject {
    func setMode(_ mode: Mode)
    func showGuides(_ windows: [WindowInfo])
    func hideGuides()
    func showSearch()
    func hideSearch()
    func showLauncher()
    func hideLauncher()
    func showSettings()
    func toggleDimming()
    func showNotice(_ text: String, near frame: CGRect?)
    func flashWindow(_ frame: CGRect)
    func showFailure(_ error: any Error)
    func quit()
}
