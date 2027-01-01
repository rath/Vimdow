import AppKit
import ApplicationServices
import OSLog
import VimdowCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, CommandPresenting {
    private let service = WindowService()
    private let guides = GuideWindows()
    private let search = SearchPanel()
    private let notice = StatusNotice()
    private let focusFlash = FocusFlash()
    private let dimming = DimController()
    private let settingsStore = SettingsStore()
    private lazy var launcher = LauncherController(store: settingsStore)
    private var settingsWindow: SettingsWindowController?
    private let logger = Logger(subsystem: "rath.toys.VimdowManager", category: "WindowControl")
    private lazy var coordinator = CommandCoordinator(windows: service, presentation: self,
                                                      preferences: { [settingsStore] in settingsStore.preferences })
    private var shortcuts: ShortcutController?
    private var permissionAlert: NSAlert?
    private var reportedConflicts: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        service.showsTmuxPaneNumbers = settingsStore.showsTmuxPaneNumbers
        settingsStore.onTmuxPaneNumbersChange = { [weak self] in self?.service.showsTmuxPaneNumbers = $0 }
        dimming.intensity = settingsStore.dimIntensity
        dimming.ownWindowNumber = { [weak self] in
            guard let window = self?.settingsWindow?.window, window.isVisible else { return nil }
            return window.windowNumber
        }
        settingsStore.onDimmingChange = { [weak self] in self?.dimming.setEnabled($0) }
        settingsStore.onDimIntensityChange = { [weak self] in self?.dimming.intensity = $0 }
        coordinator.onMarkedWindowFocus = { [weak self] id in self?.service.showTmuxPanes(in: id) }
        settingsStore.onDisplayBehaviorChange = { [weak self] in self?.coordinator.resetDisplayHistory() }
        service.onWindowClosed = { [weak self] id in self?.coordinator.windowClosed(id) }
        service.onGlideFailure = { [weak self] id, error in self?.coordinator.glideFailed(in: id, error: error) }
        search.onFinish = { [weak self] query in self?.coordinator.finishSearch(query) }
        launcher.onFinish = { [weak self] in self?.coordinator.finishLauncher() }
        launcher.prewarm()
        shortcuts = ShortcutController { [weak self] command in
            guard let self else { return }
            let requiresPermission: Bool
            switch command {
            case .enter, .escape, .settings, .quit, .launcher: requiresPermission = false
            default: requiresPermission = true
            }
            if requiresPermission && !AXIsProcessTrusted() {
                coordinator.handle(.escape)
                showPermissionAlert()
                return
            }
            coordinator.handle(command)
        }
        shortcuts?.onUnboundInput = { [weak self] in self?.coordinator.handleUnboundInput() }
        setMode(.normal)
        if settingsStore.dimsOtherWindows { dimming.setEnabled(true, animated: false) }
        if !AXIsProcessTrusted() { showPermissionAlert() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings(nil)
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        coordinator.resetDisplayHistory()
        coordinator.cancelNumberedSelection()
    }

    @objc private func activeSpaceChanged() { coordinator.cancelNumberedSelection() }

    func applicationWillTerminate(_ notification: Notification) {
        shortcuts?.stop()
        guides.hide()
        search.hide()
        launcher.hide()
        notice.hide()
        focusFlash.hide()
        dimming.stop()
    }

    func setMode(_ mode: Mode) {
        let conflicts = shortcuts?.setMode(mode) ?? []
        let duplicates = shortcuts?.duplicateBindings ?? []
        let newConflicts = Set(conflicts + duplicates).subtracting(reportedConflicts)
        let shouldExitMode = !conflicts.isEmpty && (mode == .command || mode == .quickSwitch)
        guard shouldExitMode || !newConflicts.isEmpty else { return }
        reportedConflicts.formUnion(newConflicts)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if shouldExitMode && coordinator.mode == mode { coordinator.handle(.escape) }
            guard !newConflicts.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "Some Vimdow shortcuts are unavailable"
            alert.informativeText = """
            \(newConflicts.sorted().joined(separator: "\n"))

            Another Vimdow command, another app, or macOS may already use these keys. Choose a different shortcut in Vimdow Settings. Reopen Vimdow from Applications to reach Settings.
            """
            alert.runModal()
        }
    }

    func showGuides(_ windows: [WindowInfo]) { guides.show(windows) }
    func hideGuides() { guides.hide() }
    func showSearch() { search.show() }
    func hideSearch() { search.hide() }
    func showLauncher() { launcher.show() }
    func hideLauncher() { launcher.hide() }
    func showNotice(_ text: String, near frame: CGRect?) { notice.show(text, near: frame) }
    func flashWindow(_ frame: CGRect) { focusFlash.show(frame) }
    func showSettings() {
        guard let shortcuts else { return }
        if settingsWindow == nil {
            let controller = SettingsWindowController(store: settingsStore, shortcuts: shortcuts)
            controller.onActivationChange = { [weak self] active in self?.coordinator.setSettingsActive(active) }
            settingsWindow = controller
        }
        settingsWindow?.show()
    }
    func toggleDimming() { settingsStore.setDimsOtherWindows(!settingsStore.dimsOtherWindows) }
    @objc private func openSettings(_ sender: Any?) { coordinator.handle(.settings) }
    func quit() { NSApp.terminate(nil) }

    func showFailure(_ error: any Error) {
        logger.error("\(error.localizedDescription, privacy: .public)")
        if error as? WindowFailure == .permissionDenied { showPermissionAlert() }
        else { NSSound.beep() }
    }

    private func showPermissionAlert() {
        guard permissionAlert == nil else { return }
        logger.notice("Accessibility permission missing for \(Bundle.main.bundleURL.path, privacy: .public), PID \(ProcessInfo.processInfo.processIdentifier)")
        // Explicit checks and a Retry button avoid terminating the app or repeatedly prompting macOS.
        let alert = NSAlert()
        permissionAlert = alert
        alert.messageText = "Allow Vimdow to control windows"
        alert.informativeText = "Enable Vimdow in System Settings → Privacy & Security → Accessibility. If it is already enabled after an update, remove its entry with the minus button, add this app again, and restart Vimdow.\n\nApp: \(Bundle.main.bundleURL.path)\n\nChoose Retry to check again, or press Control–Option–A after closing this dialog."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Retry")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Quit")
        let response = alert.runModal()
        permissionAlert = nil
        if response == .alertFirstButtonReturn {
            // This dialog already explains the request; opening Settings must not also
            // ask macOS to display a second accessibility prompt.
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        } else if response == .alertSecondButtonReturn && !AXIsProcessTrusted() {
            Task { @MainActor [weak self] in self?.showPermissionAlert() }
        } else if response.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 {
            NSApp.terminate(nil)
        }
    }

    private func installMenu() {
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "Vimdow")
        applicationMenu.addItem(withTitle: "About Vimdow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let settings = applicationMenu.addItem(withTitle: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "Quit Vimdow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        menu.addItem(applicationItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ] { editMenu.addItem(withTitle: title, action: action, keyEquivalent: key) }
        editItem.submenu = editMenu
        menu.addItem(editItem)
        // Vimdow shows no menu bar, but its key equivalents still reach the Settings window.
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.mainMenu = menu
    }
}
