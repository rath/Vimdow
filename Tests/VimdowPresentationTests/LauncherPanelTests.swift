import AppKit
import Testing
import VimdowCore

// Share the serialized suite with search tests: both exercise real key windows.
extension SearchPanelTests {
    @MainActor
    private final class OpenRequests {
        var pending: [String: CheckedContinuation<Void, any Error>] = [:]
        var acceptsSettings = false
    }

    private static let items = ["Terminal", "TextEdit", "Time Machine"].map {
        LauncherItem(id: "/Applications/\($0).app", name: $0, kind: .application)
    }

    @MainActor
    private func makeLauncher(queries: @escaping (String) -> Void = { _ in },
                              completions: @escaping (LauncherItem?) -> Void) -> LauncherPanel {
        _ = NSApplication.shared
        let panel = LauncherPanel()
        panel.resultsProvider = { query in
            queries(query)
            return query.isEmpty ? [] : Self.items
        }
        panel.onFinish = { [weak panel] item in completions(item); panel?.hide() }
        return panel
    }

    @MainActor
    private func editor(of panel: LauncherPanel) throws -> (NSTextField, NSTextView) {
        let field = try #require(panel.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        return (field, try #require(field.currentEditor() as? NSTextView))
    }

    @Test func launcherTypingReRanksThroughTheProviderAndArrowsClamp() throws {
        var queries: [String] = []
        var completions: [LauncherItem?] = []
        let panel = makeLauncher(queries: { queries.append($0) }, completions: { completions.append($0) })
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        #expect(panel.isVisible && panel.isKeyWindow)
        #expect(panel.results.isEmpty)
        let emptyHeight = panel.frame.height
        let top = panel.frame.maxY
        editor.insertText("te", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(queries.last == "te")
        #expect(panel.results.count == 3)
        #expect(panel.selectedIndex == 0)
        #expect(panel.frame.height > emptyHeight)
        #expect(panel.frame.maxY == top)
        for _ in 0..<5 { #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))) }
        #expect(panel.selectedIndex == 2)
        for _ in 0..<5 { #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:)))) }
        #expect(panel.selectedIndex == 0)
        editor.selectAll(nil)
        editor.delete(nil)
        #expect(queries.last == "")
        #expect(panel.results.isEmpty)
        #expect(panel.frame.height == emptyHeight)
        #expect(panel.frame.maxY == top)
        #expect(completions.isEmpty)
    }

    @Test func launcherRefreshSkipsHiddenPanelsAndReloadsOnShow() {
        var queries: [String] = []
        let panel = makeLauncher(queries: { queries.append($0) }, completions: { _ in })
        defer { panel.hide() }
        panel.reloadResults()
        #expect(queries.isEmpty)
        panel.show()
        #expect(queries == [""])
        panel.hide()
        panel.reloadResults()
        #expect(queries == [""])
        panel.show()
        #expect(queries == ["", ""])
    }

    @Test func launcherCatalogRefreshPreservesTheSelectedItemWhenRowsMove() throws {
        var items = Array(Self.items.prefix(2))
        var completions: [LauncherItem?] = []
        let panel = makeLauncher { completions.append($0) }
        panel.resultsProvider = { query in LauncherMatcher.rank(items, query: query, history: LauncherHistory()) }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        editor.insertText("te", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        let selected = Self.items[1] // TextEdit, initially the second match.
        #expect(panel.results[panel.selectedIndex].id == selected.id)
        items.append(LauncherItem(id: "/Applications/Test.app", name: "Test", kind: .application))
        panel.reloadResults() // The shorter name ranks ahead of Terminal and TextEdit.
        #expect(panel.selectedIndex == 2)
        #expect(panel.results[panel.selectedIndex].id == selected.id)
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(completions == [selected])
    }

    @Test func launcherQueryEditsAndRemovedSelectionsReturnToTheFirstMatch() throws {
        var items = Self.items
        let panel = makeLauncher { _ in }
        panel.resultsProvider = { query in query.isEmpty ? [] : items }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        editor.insertText("t", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        editor.insertText("e", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.selectedIndex == 0) // Editing the query must not retain TextEdit.
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        items.remove(at: 1)
        panel.reloadResults()
        #expect(panel.selectedIndex == 0) // A removed selection must not silently select the next row.
        #expect(panel.results.first == Self.items[0])
        items = []
        panel.reloadResults()
        #expect(panel.results.isEmpty && panel.selectedIndex == 0)
        items = Self.items
        panel.reloadResults()
        #expect(panel.results[panel.selectedIndex] == Self.items[0])
    }

    @Test func launcherReturnFinishesWithTheSelectedItemExactlyOnce() throws {
        var completions: [LauncherItem?] = []
        let panel = makeLauncher { completions.append($0) }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        editor.insertText("t", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(panel.query == "t")
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(completions == [Self.items[1]])
        #expect(!panel.isVisible)
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        #expect(completions.count == 1)
    }

    @Test func launcherReturnWithoutResultsIsIgnoredAndEscapeCancels() throws {
        var completions: [LauncherItem?] = []
        let panel = makeLauncher { completions.append($0) }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(completions.isEmpty)
        #expect(panel.isVisible)
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(completions == [nil])
        #expect(!panel.isVisible)
    }

    @Test func launcherMarkedTextKeepsReturnEscapeAndArrowsInsideTheInputMethod() throws {
        var completions: [LauncherItem?] = []
        let panel = makeLauncher { completions.append($0) }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        #expect(panel.query == "한")
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)),
                         #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:))] {
            #expect(!panel.control(field, textView: editor, doCommandBy: selector))
        }
        #expect(completions.isEmpty)
        editor.unmarkText()
        editor.insertText("글", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.query == "한글")
        #expect(panel.results.count == 3)
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(completions == [Self.items[0]])
    }

    @Test func launcherResignKeyCancelsOnceAndShowResetsState() throws {
        var completions: [LauncherItem?] = []
        let panel = makeLauncher { completions.append($0) }
        defer { panel.hide() }
        panel.show()
        let (field, editor) = try editor(of: panel)
        editor.insertText("ti", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(panel.selectedIndex == 1)
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        #expect(completions == [nil])
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        #expect(completions.count == 1)
        panel.show()
        #expect(panel.query == "")
        #expect(panel.results.isEmpty)
        #expect(panel.selectedIndex == 0)
        #expect(panel.isKeyWindow)
        panel.makeFirstResponder(nil)
        panel.makeFirstResponder(field)
        #expect(completions.count == 1)
    }

    /// Depends on the installed macOS, so it checks shape rather than exact contents.
    @Test func launcherCatalogResolvesHumanPaneNamesAndSkipsExcludedPanes() throws {
        let panes = LauncherScan.settingsPanes()
        #expect(panes.count > 10)
        #expect(panes.allSatisfy { !$0.name.isEmpty && $0.kind == .settingsPane })
        #expect(panes.allSatisfy { !LauncherScan.excludedPaneIDs.contains($0.id) })
        #expect(!panes.contains { $0.name == "PowerPreferences" })
        #expect(!LauncherMatcher.rank(panes, query: "Wi-Fi", history: LauncherHistory()).isEmpty)
        let battery = try #require(panes.first { $0.id == "com.apple.Battery-Settings.extension" })
        #expect(battery.name != "PowerPreferences")
        #expect(!battery.aliases.isEmpty)
    }

    @Test func koreanSystemPanesKeepTheirEnglishSearchNames() throws {
        let panes = LauncherScan.settingsPanes(preferredLanguages: ["ko-KR"])
        for (korean, english) in [("배터리", "Battery"), ("일반", "General")] {
            let pane = try #require(panes.first { $0.name == korean })
            for query in [korean, english] {
                #expect(LauncherMatcher.rank(panes, query: query, history: LauncherHistory()).contains(pane))
            }
        }
        let extensionRoot = URL(fileURLWithPath: LauncherScan.paneRoots[0])
        let general = try #require(Bundle(url: extensionRoot.appendingPathComponent("GeneralSettings.appex")))
        let battery = try #require(Bundle(url: extensionRoot.appendingPathComponent("PowerPreferences.appex")))
        #expect(LauncherScan.legacyLocalizedString("CFBundleDisplayName", table: "InfoPlist",
                                                    in: general, languages: ["ko-KR"]) == "일반")
        #expect(LauncherScan.legacyLocalizedString("BATTERY_PREF_TITLE", table: "Localizable",
                                                    in: battery, languages: ["en"]) == "Battery")
    }

    @Test func launcherCatalogFindsSystemApplicationsWithoutDuplicates() {
        let applications = LauncherScan.applications()
        #expect(applications.contains { $0.id == "/System/Applications/System Settings.app" })
        #expect(applications.contains { $0.id == "/System/Library/CoreServices/Finder.app" })
        #expect(applications.contains { $0.id == "/System/Library/CoreServices/Applications/Keychain Access.app" })
        let safari = URL(fileURLWithPath: "/Applications/Safari.app").resolvingSymlinksInPath()
        let safariResults = LauncherMatcher.rank(applications, query: "Safari", history: LauncherHistory())
        #expect(safariResults.contains { $0.id == safari.path })
        #expect(Set(applications.map(\.id)).count == applications.count)
    }

    @Test func launcherCatalogRequiresAnExecutableApplicationBundle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let empty = root.appendingPathComponent("Empty.app")
        try Data().write(to: empty)
        #expect(LauncherScan.application(at: empty, fileManager: fm) == nil)
        for (name, type, executable) in [("Missing", "APPL", false), ("WrongType", "BNDL", true),
                                         ("Valid", "APPL", true), ("FinderType", "FNDR", true)] {
            let url = root.appendingPathComponent("\(name).app")
            let contents = url.appendingPathComponent("Contents")
            let binary = contents.appendingPathComponent("MacOS/Test")
            try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "local.vimdow-test.\(name)", "CFBundlePackageType": type,
                        "CFBundleExecutable": "Test", "CFBundleName": name]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            if executable {
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
            }
            #expect((LauncherScan.application(at: url, fileManager: fm) != nil) == (executable && type != "BNDL"))
        }
    }

    @Test func launcherLearnsOnlySuccessfulCurrentSelections() async throws {
        _ = NSApplication.shared
        let suite = "vimdow.launcher-tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let requests = OpenRequests()
        let controller = LauncherController(store: store, openApplication: { url in
            try await withCheckedThrowingContinuation { requests.pending[url.path] = $0 }
        }, openSettings: { _ in requests.acceptsSettings })
        let first = Self.items[0], second = Self.items[1], third = Self.items[2]
        func settle(_ item: LauncherItem, succeeds: Bool) async throws {
            let continuation = try #require(requests.pending[item.id])
            requests.pending.removeValue(forKey: item.id)
            if succeeds { continuation.resume() }
            else { continuation.resume(throwing: CocoaError(.fileNoSuchFile)) }
            try await Task.sleep(for: .milliseconds(20))
        }
        controller.open(first, query: "te")
        controller.open(second, query: " TE ")
        try await Task.sleep(for: .milliseconds(20))
        #expect(store.launcherHistory.entries.isEmpty)
        try await settle(second, succeeds: true)
        try await settle(first, succeeds: true)
        #expect(store.launcherHistory.preferredItemID(for: "te") == second.id)
        controller.open(first, query: "te")
        controller.open(third, query: "ti")
        try await Task.sleep(for: .milliseconds(20))
        try await settle(third, succeeds: true)
        try await settle(first, succeeds: true)
        #expect(store.launcherHistory.preferredItemID(for: "te") == first.id)
        #expect(store.launcherHistory.preferredItemID(for: "ti") == third.id)
        controller.open(first, query: "te")
        controller.open(second, query: "te")
        try await Task.sleep(for: .milliseconds(20))
        try await settle(second, succeeds: false)
        try await settle(first, succeeds: true)
        #expect(store.launcherHistory.preferredItemID(for: "te") == first.id)
        #expect(store.launcherHistory.useCount(of: first.id) == 2)
        controller.open(first, query: "old")
        try await Task.sleep(for: .milliseconds(20))
        store.restoreDefaults()
        try await settle(first, succeeds: true)
        #expect(store.launcherHistory.entries.isEmpty)
        let pane = LauncherItem(id: "com.apple.General-Settings.extension", name: "General", kind: .settingsPane)
        controller.open(pane, query: "gen")
        #expect(store.launcherHistory.entries.isEmpty)
        requests.acceptsSettings = true
        controller.open(pane, query: "gen")
        #expect(store.launcherHistory.preferredItemID(for: "gen") == pane.id)
    }
}
