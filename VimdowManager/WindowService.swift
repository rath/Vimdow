import AppKit
import ApplicationServices
import VimdowCore

/// Owns AX references. No AX object escapes into the command model or the UI.
@MainActor
final class WindowService: WindowControlling {
    private struct Handle {
        let pid: pid_t
        let app: AXUIElement
        let window: AXUIElement
    }

    private var handles: [UUID: Handle] = [:]
    private var retainedWindows: Set<UUID> = []
    private var destructionObservers: [pid_t: AXObserver] = [:]
    var onWindowClosed: ((UUID) -> Void)?
    private let tmuxPanes = TmuxPaneDisplay()
    var showsTmuxPaneNumbers: Bool {
        get { tmuxPanes.isEnabled }
        set { tmuxPanes.isEnabled = newValue }
    }
    private lazy var animator = WindowAnimator { [unowned self] id, frame, previous, isFinal, anchor in
        try self.applyGlide(frame, previous: previous, isFinal: isFinal, anchor: anchor, of: id)
    }

    /// Reports failures of glides that continue after `setFrame` returns.
    var onGlideFailure: ((UUID, any Error) -> Void)? {
        get { animator.onFailure }
        set { animator.onFailure = newValue }
    }

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func windows() throws -> [WindowInfo] {
        try requirePermission()
        // Listing matches AX frames against on-screen bounds, so glides land first.
        if let (_, error) = animator.finishAll().first { throw error }
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        var visible: [pid_t: [CGRect]] = [:]
        for entry in raw {
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            visible[pid, default: []].append(frame)
        }
        var scan = WindowScan()
        let focused = try NSWorkspace.shared.frontmostApplication.flatMap { running in
            try scan.read(from: running.processIdentifier) { try focusedWindow(in: running) }
        }
        var result: [(info: WindowInfo, pid: pid_t, index: Int)] = []
        var live: Set<UUID> = []
        for pid in visible.keys.sorted() {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            let value = try scan.read(from: pid) { try attribute(app, kAXWindowsAttribute) }
            guard let elements = value as? [AXUIElement] else { continue }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Application"
            var remaining = visible[pid, default: []]
            for (index, element) in elements.enumerated() {
                if remaining.isEmpty { break }
                AXUIElementSetMessagingTimeout(element, 0.25)
                guard let frame = try scan.read(from: pid, { try frame(of: element) }),
                      frame.width >= 50, frame.height >= 50,
                      let match = remaining.firstIndex(where: { FocusResolution.matches($0, frame, tolerance: 1) }),
                      try scan.read(from: pid, { try isMinimized(element) }) == false else { continue }
                // Minimized windows can keep the exact bounds of a visible sibling.
                // Each WindowServer entry accounts for at most one AX window.
                remaining.remove(at: match)
                let id = remember(Handle(pid: pid, app: app, window: element))
                live.insert(id)
                result.append((WindowInfo(id: id, name: name, frame: frame, isFocused: focused?.id == id), pid, index))
            }
        }
        // Absence from this desktop does not mean a window closed. Keep its identity
        // through minimization, hiding and Space changes so history still belongs to it.
        for (id, handle) in handles where !live.contains(id) && !retainedWindows.contains(id) {
            _ = try scan.read(from: handle.pid) { try isWindowAlive(id) }
        }
        // Permission may have been revoked during the scan. Never silently treat that as an empty desktop.
        try requirePermission()
        return result.sorted {
            if $0.info.frame.minX != $1.info.frame.minX { return $0.info.frame.minX < $1.info.frame.minX }
            if $0.pid != $1.pid { return $0.pid < $1.pid }
            return $0.index < $1.index
        }.map(\.info)
    }

    func focusedWindow() throws -> WindowInfo {
        try requirePermission()
        guard let running = NSWorkspace.shared.frontmostApplication else { throw WindowFailure.noFocusedWindow }
        return try focusedWindow(in: running)
    }

    private func focusedWindow(in running: NSRunningApplication) throws -> WindowInfo {
        guard running.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            throw WindowFailure.noFocusedWindow
        }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let value: CFTypeRef
        do { value = try attribute(app, kAXFocusedWindowAttribute) }
        catch WindowFailure.accessibility(let code) where code == AXError.noValue.rawValue {
            throw WindowFailure.noFocusedWindow
        }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw WindowFailure.noFocusedWindow }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        let id = remember(Handle(pid: running.processIdentifier, app: app, window: element))
        // A gliding window reports its destination so that repeated steps add up.
        let bounds = try animator.destination(of: id) ?? frame(of: element)
        return WindowInfo(id: id, name: running.localizedName ?? "Application", frame: bounds, isFocused: true)
    }

    func retainWindows(_ ids: Set<UUID>) {
        retainedWindows = ids
        // Unmarking does not discard a live window's identity or its history.
        // The next scan checks unmarked, off-screen handles for confirmed closure.
    }

    func isWindowAlive(_ id: UUID) throws -> Bool {
        try requirePermission()
        guard let handle = handles[id] else { return false }
        guard let running = NSRunningApplication(processIdentifier: handle.pid), !running.isTerminated else {
            forget(id)
            return false
        }
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(handle.window, kAXRoleAttribute as CFString, &value)
        if result == .invalidUIElement {
            forget(id)
            return false
        }
        try check(result)
        return true
    }

    func focus(_ id: UUID, movePointer: Bool) throws {
        tmuxPanes.cancel()
        try requirePermission()
        let handle = try handle(for: id)
        let bounds = try animator.destination(of: id) ?? frame(of: handle.window)
        let mainResult = AXUIElementSetAttributeValue(handle.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        if mainResult != .attributeUnsupported { try check(mainResult) }
        let raiseResult = AXUIElementPerformAction(handle.window, kAXRaiseAction as CFString)
        if raiseResult != .actionUnsupported { try check(raiseResult) }
        try check(AXUIElementSetAttributeValue(handle.app, kAXFrontmostAttribute as CFString, kCFBooleanTrue))
        if movePointer { CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY)) }
    }

    func showTmuxPanes(in id: UUID) {
        guard let handle = handles[id],
              let bundle = NSRunningApplication(processIdentifier: handle.pid)?.bundleIdentifier,
              ["com.mitchellh.ghostty", "com.apple.Terminal", "org.alacritty"].contains(bundle) else { return }
        tmuxPanes.show(terminalPID: handle.pid) { [weak self] in
            (try? self?.focusedWindow().id) == id
        }
    }

    func finishFrameChange(of id: UUID) throws -> CGRect? { try animator.finish(id) }

    func setFrame(_ desired: CGRect, of id: UUID, animated: Bool, anchor: ResizeAnchor?,
                  completion: @escaping @MainActor (FrameChange) -> Void) throws {
        try requirePermission()
        let handle = try handle(for: id)
        let element = handle.window
        guard desired.minX.isFinite, desired.minY.isFinite, desired.width.isFinite, desired.height.isFinite,
              desired.width > 0, desired.height > 0 else { throw WindowFailure.unsupportedOperation }
        func settled(_ result: Result<CGRect, any Error>) {
            switch result {
            case .success(let frame): completion(.applied(frame))
            case .failure:
                if let actual = try? frame(of: element) { completion(.interrupted(actual)) }
            }
        }
        guard animated else {
            animator.cancel(id)
            let result = Result {
                try withoutEnhancedUserInterface(of: handle.app) { try place(element, at: desired, anchor: anchor) }
            }
            settled(result)
            _ = try result.get()
            return
        }
        let current = try animator.presentedFrame(of: id) ?? frame(of: element)
        if current.size != desired.size { try requireSettable(element, kAXSizeAttribute) }
        if current.origin != desired.origin { try requireSettable(element, kAXPositionAttribute) }
        try animator.glide(id, from: current, to: desired, anchor: anchor, completion: settled)
    }

    /// Applies one glide frame. Intermediate frames set only what changed, back to
    /// back, so that edges meant to stay put barely shift between the two calls.
    private func applyGlide(_ frame: CGRect, previous: CGRect, isFinal: Bool,
                            anchor: ResizeAnchor?, of id: UUID) throws -> CGRect {
        guard let handle = handles[id] else { throw WindowFailure.unavailableWindow }
        let element = handle.window
        return try withoutEnhancedUserInterface(of: handle.app) {
            if isFinal || anchor != nil {
                return try place(element, at: frame, anchor: anchor)
            }
            if frame.origin != previous.origin { try setPosition(frame.origin, of: element) }
            if frame.size != previous.size { try setSize(frame.size, of: element) }
            return frame
        }
    }

    /// Runs `change` with the app's enhanced user interface off. Assistive apps
    /// turn it on, and AppKit then animates every frame change made through
    /// Accessibility: one step takes about 80 ms to land, and steps repeated
    /// faster than that stall the window until they stop. Keeping it off only
    /// for the change itself leaves those apps unaffected.
    private func withoutEnhancedUserInterface<T>(of app: AXUIElement, _ change: () throws -> T) throws -> T {
        let attribute = "AXEnhancedUserInterface" as CFString
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute, &value) == .success, value as? Bool == true else {
            return try change()
        }
        // Chrome applies both values yet reports kAXErrorNotImplemented, so the
        // results cannot tell whether a call took effect. Always restore it, even
        // when the change fails.
        AXUIElementSetAttributeValue(app, attribute, kCFBooleanFalse)
        defer { AXUIElementSetAttributeValue(app, attribute, kCFBooleanTrue) }
        return try change()
    }

    private func place(_ element: AXUIElement, at desired: CGRect, anchor: ResizeAnchor?) throws -> CGRect {
        var current = try frame(of: element)
        if current.size != desired.size { try requireSettable(element, kAXSizeAttribute) }
        if current.origin != desired.origin { try requireSettable(element, kAXPositionAttribute) }
        // Move before resizing: apps can constrain size to the current display.
        // Resizing on the smaller source display can otherwise prevent a window
        // from filling the larger destination display.
        let growing = desired.width > current.width || desired.height > current.height
        if current.origin != desired.origin, anchor == nil || growing {
            try setPosition(desired.origin, of: element)
            current = try frame(of: element)
        }
        if current.size != desired.size {
            try setSize(desired.size, of: element)
            current = try frame(of: element)
        }
        // AX can accept a size request while the app enforces a minimum or size increment.
        let origin = anchor == .bottomRight
            ? CGPoint(x: desired.maxX - current.width, y: desired.maxY - current.height)
            : desired.origin
        if current.origin != origin {
            try requireSettable(element, kAXPositionAttribute)
            try setPosition(origin, of: element)
            current = try frame(of: element)
        }
        return current
    }

    private func setPosition(_ origin: CGPoint, of element: AXUIElement) throws {
        var position = origin
        guard let value = AXValueCreate(.cgPoint, &position) else { throw WindowFailure.unsupportedOperation }
        try check(AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value))
    }

    private func setSize(_ size: CGSize, of element: AXUIElement) throws {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { throw WindowFailure.unsupportedOperation }
        try check(AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value))
    }

    func screenFrames() -> [CGRect] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CGDisplayBounds(number.uint32Value)
        }
    }

    func visibleScreenFrames() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map {
            WindowGeometry.quartzFrame(from: $0.visibleFrame, primaryHeight: primary.frame.height)
        }
    }

    private func requirePermission() throws {
        guard AXIsProcessTrusted() else { throw WindowFailure.permissionDenied }
    }

    private func remember(_ handle: Handle) -> UUID {
        if let existing = handles.first(where: { $0.value.pid == handle.pid && CFEqual($0.value.window, handle.window) }) {
            return existing.key
        }
        let id = UUID()
        handles[id] = handle
        observeDestruction(of: handle)
        return id
    }

    private func observeDestruction(of handle: Handle) {
        if destructionObservers[handle.pid] == nil {
            var observer: AXObserver?
            let status = AXObserverCreate(handle.pid, { _, element, _, context in
                guard let context else { return }
                let service = Unmanaged<WindowService>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated {
                    if let id = service.handles.first(where: { CFEqual($0.value.window, element) })?.key {
                        service.forget(id)
                    }
                }
            }, &observer)
            guard status == .success, let observer else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            destructionObservers[handle.pid] = observer
        }
        if let observer = destructionObservers[handle.pid] {
            // Apps without destruction notifications are checked during subsequent window scans.
            AXObserverAddNotification(observer, handle.window, kAXUIElementDestroyedNotification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
        }
    }

    @objc private func applicationTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        for (id, handle) in handles where handle.pid == app.processIdentifier { forget(id) }
    }

    private func forget(_ id: UUID) {
        guard let handle = handles.removeValue(forKey: id) else { return }
        animator.cancel(id)
        retainedWindows.remove(id)
        if !handles.values.contains(where: { $0.pid == handle.pid }) {
            // Releasing the observer removes its source from the run loop.
            destructionObservers.removeValue(forKey: handle.pid)
        }
        onWindowClosed?(id)
    }

    private func handle(for id: UUID) throws -> Handle {
        guard let handle = handles[id], NSRunningApplication(processIdentifier: handle.pid) != nil else {
            throw WindowFailure.unavailableWindow
        }
        return handle
    }

    private func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef {
        var value: CFTypeRef?
        try check(AXUIElementCopyAttributeValue(element, name as CFString, &value))
        guard let value else { throw WindowFailure.unavailableWindow }
        return value
    }

    private func frame(of element: AXUIElement) throws -> CGRect {
        let positionValue = try attribute(element, kAXPositionAttribute)
        let sizeValue = try attribute(element, kAXSizeAttribute)
        guard CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            throw WindowFailure.unsupportedOperation
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { throw WindowFailure.unsupportedOperation }
        return CGRect(origin: position, size: size)
    }

    private func requireSettable(_ element: AXUIElement, _ name: String) throws {
        var settable = DarwinBoolean(false)
        try check(AXUIElementIsAttributeSettable(element, name as CFString, &settable))
        guard settable.boolValue else { throw WindowFailure.unsupportedOperation }
    }

    private func check(_ error: AXError) throws {
        switch error {
        case .success: return
        case .apiDisabled: throw WindowFailure.permissionDenied
        case .invalidUIElement: throw WindowFailure.unavailableWindow
        case .attributeUnsupported, .actionUnsupported, .notImplemented: throw WindowFailure.unsupportedOperation
        default: throw WindowFailure.accessibility(error.rawValue)
        }
    }

    private func isMinimized(_ window: AXUIElement) throws -> Bool {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
        if status == .attributeUnsupported || status == .notImplemented || status == .noValue { return false }
        try check(status)
        return value as? Bool == true
    }
}
