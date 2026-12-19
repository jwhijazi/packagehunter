import AppKit
import SwiftData
import SwiftUI

// PackageHunter
//   PackageHunter                      the app
//   APP_STORE=<file> PackageHunter     use another database (tests, experiments)
//   APP_SNAPSHOT=<dir> PackageHunter   save a PNG of every sidebar page and Settings tab in light and dark mode, then quit
//   APP_SEED=1 PackageHunter           fill an empty /tmp store with sample apps (tools/snap.sh)
//   APP_FORCE_SCANNING=1 PackageHunter show the list's scanning state (snapshots)
//   APP_DISABLE_SCAN=1 PackageHunter   never scan on launch (empty-state snapshots)
//   PackageHunter --selftest           run the self-test on a /tmp store and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> PackageHunter      run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 PackageHunter           draw the 8 pt grid and the layout probes over the window

struct PackageHunterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(container: Store.makeContainer())

    var body: some Scene {
        Window("PackageHunter", id: "main") {
            ContentView()
                .environment(model)
                .onAppear { delegate.attach(model: model) }
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                .frame(minWidth: 760, minHeight: 480)
        }
        .modelContainer(model.container)
        .defaultSize(width: 1100, height: 720)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .sidebar) {
                Button("Command Palette") { model.commandPalettePresented.toggle() }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("Search") { model.requestSearchFocus() }
                    .keyboardShortcut("f", modifiers: [.command])
            }
            CommandMenu("Package") {
                if let app = model.selectedApp() {
                    Button(PackageAction.update.title(for: app)) {
                        PackageAction.update.perform(for: app, model: model)
                    }
                    .disabled(!PackageAction.update.isAvailable(for: app, model: model))
                    Button(PackageAction.check.title(for: app)) {
                        PackageAction.check.perform(for: app, model: model)
                    }
                    .disabled(!PackageAction.check.isAvailable(for: app, model: model))
                    Button(PackageAction.askAI.title(for: app)) { model.toggleAskAI() }
                    .keyboardShortcut("i", modifiers: [.option, .command])
                    Button(PackageAction.reveal.title(for: app)) {
                        PackageAction.reveal.perform(for: app, model: model)
                    }
                    .keyboardShortcut("r", modifiers: [.option, .command])
                    Button(PackageAction.copyPath.title(for: app)) {
                        PackageAction.copyPath.perform(for: app, model: model)
                    }
                    .keyboardShortcut("c", modifiers: [.shift, .command])
                    if PackageAction.openHomepage.isAvailable(for: app, model: model) {
                        Button(PackageAction.openHomepage.title(for: app)) {
                            PackageAction.openHomepage.perform(for: app, model: model)
                        }
                    }
                    if PackageAction.pin.isAvailable(for: app, model: model) {
                        Button(PackageAction.pin.title(for: app)) {
                            PackageAction.pin.perform(for: app, model: model)
                        }
                    }
                    Button(PackageAction.favorite.title(for: app)) {
                        PackageAction.favorite.perform(for: app, model: model)
                    }
                    .keyboardShortcut("d", modifiers: [.command])
                    Divider()
                    Button(role: .destructive) {
                        PackageAction.remove.perform(for: app, model: model)
                    } label: {
                        Text(PackageAction.remove.title(for: app))
                    }
                    .keyboardShortcut(.delete, modifiers: [.command])
                    .disabled(!PackageAction.remove.isAvailable(for: app, model: model))
                } else {
                    Button("No Package Selected") {}
                        .disabled(true)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Quick Search") { model.quickSearchToggle?() }
                Button("Scan Now") { model.scanNow() }
                    .keyboardShortcut("r", modifiers: [.command])
                Button(model.listViewMode == .list ? "Show as Table" : "Show as List") {
                    model.toggleListViewMode()
                }
                .keyboardShortcut("t", modifiers: [.control, .command])
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

final class QuickSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appModel: AppModel?
    private var statusItem: NSStatusItem?
    private var quickSearchPanel: QuickSearchPanel?
    private var globalHotKey: GlobalHotKey?

    /// Wire the model to the menu-bar item, panel, and global
    /// shortcut (S-037). Called once when the main window appears.
    func attach(model: AppModel) {
        guard appModel == nil else { return }
        appModel = model
        model.onQuickSearchOpenMain = { [weak self] in
            self?.closePanel()
            NSApp.activate(ignoringOtherApps: true)
            self?.frontMainWindow()
        }
        model.onQuickSearchClose = { [weak self] in self?.closePanel() }
        model.quickSearchToggle = { [weak self] in self?.togglePanel() }
        syncStatusItem()
        // Option-Command-F, from any app. No permission needed.
        globalHotKey = GlobalHotKey(keyCode: 3, modifiers: UInt32(256 | 2048)) { [weak self] in
            self?.togglePanel()
        }
    }

    private func syncStatusItem() {
        guard let model = appModel else { return }
        if model.showMenuBarItem {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Quick Search")
            item.button?.action = #selector(togglePanelFromStatusItem)
            item.button?.target = self
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            closePanel()
        }
    }

    @objc private func togglePanelFromStatusItem() {
        togglePanel()
    }

    func togglePanel() {
        guard let panel = quickSearchPanel else {
            showPanel()
            return
        }
        if panel.isVisible { closePanel() } else { showPanel() }
    }

    private func closePanel() {
        quickSearchPanel?.orderOut(nil)
    }

    private func showPanel() {
        guard let model = appModel else { return }
        let panel = quickSearchPanel ?? makePanel(model: model)
        quickSearchPanel = panel
        positionPanel(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    private func makePanel(model: AppModel) -> QuickSearchPanel {
        let hosting = NSHostingController(rootView: QuickSearchView().environment(model).modelContainer(model.container).themed())
        hosting.sizingOptions = [.preferredContentSize]
        let panel = QuickSearchPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
            styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = hosting
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level.floating
        panel.collectionBehavior = NSWindow.CollectionBehavior.canJoinAllSpaces
        panel.hasShadow = true
        panel.isMovable = false
        panel.backgroundColor = NSColor.clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak panel] _ in
            // queue is .main, so this runs on the main actor.
            MainActor.assumeIsolated { panel?.orderOut(nil) }
        }
        return panel
    }

    private func positionPanel(_ panel: QuickSearchPanel) {
        let height = min(panel.contentViewController?.view.fittingSize.height ?? 420, 520)
        panel.setContentSize(NSSize(width: 360, height: height))
        guard let buttonWindow = statusItem?.button?.window else {
            panel.center()
            return
        }
        let buttonFrame = buttonWindow.frame
        let screen = NSScreen.screens.first { $0.frame.contains(buttonFrame.origin) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? buttonFrame
        var x = buttonFrame.minX + (buttonFrame.width - 360) / 2
        x = min(max(x, visible.minX + 8), visible.maxX - 360 - 8)
        let y = buttonFrame.minY - height - 8
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func frontMainWindow() {
        let main = NSApp.windows.first { $0.title == "PackageHunter" && $0.canBecomeMain }
            ?? NSApp.windows.first { $0.canBecomeMain }
        main?.makeKeyAndOrderFront(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from a terminal, the process is not a foreground app yet.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        NotificationCenter.default.addObserver(
            forName: .packageHunterMenuBarVisibility, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncStatusItem() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// The self-test's result becomes the exit code, after a normal quit.
    func applicationWillTerminate(_ notification: Notification) {
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}

/// Where the data lives: ~/Library/Application Support/PackageHunter/PackageHunter.store
enum Store {
    /// True when APP_STORE points somewhere else (tests, snapshots, seed data).
    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let dir = URL.applicationSupportDirectory.appending(path: "PackageHunter", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "PackageHunter.store")
    }

    static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: DiscoveredApp.self, configurations: ModelConfiguration(url: url))
        } catch {
            fatalError("Could not open the database at \(url.path): \(error)")
        }
    }
}
