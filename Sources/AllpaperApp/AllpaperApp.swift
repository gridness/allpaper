// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AllpaperControl
import AppKit
import UniformTypeIdentifiers

@main
struct AllpaperApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let wallpaper = DesktopWallpaper()
    private let lockScreen = LockScreenWallpaper()
    private let preferences = UserDefaults.standard
    private let pathKey = "wallpaperPath"
    private let pauseKey = "wallpaperPaused"
    private let lockScreenKey = "lockScreenEnabled"
    private var selection: URL?
    private var changeID = 0
    private var server: ControlServer?
    private var updater: UpdaterController?
    private var statusItem: NSStatusItem?
    private var pauseItem: NSMenuItem?
    private var clearItem: NSMenuItem?
    private var lockScreenItem: NSMenuItem?
    private var checkForUpdatesItem: NSMenuItem?
    private var automaticUpdatesItem: NSMenuItem?
    private var openPanel: NSOpenPanel?

    private var lockScreenEnabled: Bool { preferences.bool(forKey: lockScreenKey) }

    func applicationWillFinishLaunching(_ notification: Notification) {
        wallpaper.startObserving()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            server = try ControlServer { [weak self] request in
                guard let self else { return Reply("Allpaper is shutting down.", success: false) }
                return await self.handle(request)
            } quit: {
                NSApp.terminate(nil)
            }
        } catch ControlError.serverAlreadyRunning {
            NSApp.terminate(nil)
            return
        } catch {
            showError(error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        perform { try lockScreen.recover() }
        wallpaper.paused = preferences.bool(forKey: pauseKey)
        lockScreen.statusDidChange = { [weak self] in
            guard let self else { return }
            wallpaper.useNativeRenderer(lockScreen.active)
            updateMenu()
        }
        let updaterController = UpdaterController()
        updaterController.onStateChange = { [weak self] in
            self?.updateMenu()
        }
        updater = updaterController
        installMenu()
        if let path = preferences.string(forKey: pathKey) {
            let change = changeID
            Task { [weak self] in
                guard let self, change == self.changeID else { return }
                try? await self.setWallpaper(URL(fileURLWithPath: path))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        server = nil
        wallpaper.shutDown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do {
            try lockScreen.stop()
            return .terminateNow
        } catch {
            showError(error.localizedDescription)
            return .terminateCancel
        }
    }

    private func installMenu() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            button.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "Allpaper")
            button.image?.isTemplate = true
            if button.image == nil { button.title = "◫" }
            button.toolTip = "Allpaper"
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let choose = NSMenuItem(title: "Choose Wallpaper…", action: #selector(chooseWallpaper), keyEquivalent: "")
        let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        let lock = NSMenuItem(title: "Animate on Lock Screen", action: #selector(toggleLockScreen), keyEquivalent: "")
        let clear = NSMenuItem(title: "Use System Wallpaper", action: #selector(clearFromMenu), keyEquivalent: "")
        let checkForUpdates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        let automaticUpdates = NSMenuItem(title: "Automatically Check for Updates", action: #selector(toggleAutomaticUpdates), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit Allpaper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in [choose, pause, lock, clear] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for item in [checkForUpdates, automaticUpdates] {
            item.target = self
            menu.addItem(item)
        }
        quit.target = NSApp
        menu.addItem(.separator())
        menu.addItem(quit)
        status.menu = menu
        statusItem = status
        pauseItem = pause
        lockScreenItem = lock
        clearItem = clear
        checkForUpdatesItem = checkForUpdates
        automaticUpdatesItem = automaticUpdates
        updateMenu()
    }

    private func updateMenu() {
        pauseItem?.title = wallpaper.paused ? "Resume" : "Pause"
        pauseItem?.isEnabled = selection != nil
        clearItem?.isEnabled = selection != nil
        lockScreenItem?.state = lockScreenEnabled ? .on : .off
        lockScreenItem?.isEnabled = LockScreenWallpaper.supported
        lockScreenItem?.toolTip = lockScreenStatus
        checkForUpdatesItem?.isEnabled = updater?.canCheckForUpdates ?? false
        automaticUpdatesItem?.isEnabled = updater?.isAvailable ?? false
        automaticUpdatesItem?.state = (updater?.automaticallyChecksForUpdates ?? false) ? .on : .off
    }

    @objc private func chooseWallpaper() {
        if let openPanel {
            openPanel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Wallpaper"
        panel.prompt = "Set Wallpaper"
        panel.allowedContentTypes = [.gif, .mpeg4Movie, .quickTimeMovie]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = selection?.deletingLastPathComponent()
        openPanel = panel
        activate()
        panel.begin { [weak self] response in
            guard let self else { return }
            self.openPanel = nil
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await self.setWallpaper(url)
                } catch is CancellationError {
                    return
                } catch {
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    @objc private func togglePause() { perform { try setPaused(!wallpaper.paused) } }

    @objc private func toggleLockScreen() { perform { try setLockScreen(!lockScreenEnabled) } }

    @objc private func clearFromMenu() { perform { try clearWallpaper() } }

    @objc private func checkForUpdates() { updater?.checkForUpdates() }

    @objc private func toggleAutomaticUpdates() {
        guard let updater else { return }
        updater.automaticallyChecksForUpdates.toggle()
    }

    private func setPaused(_ paused: Bool) throws {
        guard paused != wallpaper.paused else { return }
        if paused { try lockScreen.stop() }
        wallpaper.paused = paused
        preferences.set(paused, forKey: pauseKey)
        if !paused { startLockScreenIfNeeded() }
        updateMenu()
    }

    private func setLockScreen(_ enabled: Bool) throws {
        guard LockScreenWallpaper.supported else { throw LockScreenError.unsupported }
        if enabled, lockScreenEnabled, lockScreen.isPreparingOrApplied { return }
        try lockScreen.stop()
        preferences.set(enabled, forKey: lockScreenKey)
        if enabled { startLockScreenIfNeeded() }
        updateMenu()
    }

    private func startLockScreenIfNeeded() {
        if lockScreenEnabled, !wallpaper.paused, let selection {
            lockScreen.start(selection)
        }
    }

    private var lockScreenStatus: String {
        guard LockScreenWallpaper.supported else { return LockScreenError.unsupported.localizedDescription }
        return lockScreenEnabled ? "Lock screen is on. \(lockScreen.status)" : "Lock screen is off."
    }

    private func clearWallpaper() throws {
        changeID += 1
        try lockScreen.stop()
        wallpaper.setMedia(nil)
        selection = nil
        preferences.removeObject(forKey: pathKey)
        try setPaused(false)
        updateMenu()
    }

    private func setWallpaper(_ url: URL) async throws {
        changeID += 1
        let change = changeID
        let media = try await Media.load(url)
        guard change == changeID else { throw CancellationError() }
        try lockScreen.stop()
        wallpaper.setMedia(media)
        selection = url
        preferences.set(url.path, forKey: pathKey)
        startLockScreenIfNeeded()
        updateMenu()
    }

    private func handle(_ request: Request) async -> Reply {
        switch request.action {
        case .set:
            guard let path = request.path, path.hasPrefix("/"), !path.utf8.contains(0) else {
                return Reply("Choose a local wallpaper file.", success: false)
            }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            do {
                try await setWallpaper(url)
                return Reply("Wallpaper set to \(url.path)")
            } catch is CancellationError {
                return Reply("A newer wallpaper command replaced this request.", success: false)
            } catch {
                return Reply(error.localizedDescription, success: false)
            }
        case .pause, .resume:
            guard selection != nil else { return Reply("No wallpaper selected.", success: false) }
            let paused = request.action == .pause
            let message = if paused {
                "Wallpaper paused."
            } else if wallpaper.isPausedForGaming {
                "Wallpaper will resume when Game Mode ends or AC power is connected."
            } else {
                "Wallpaper resumed."
            }
            return performCommand(message) {
                try setPaused(paused)
            }
        case .clear:
            return performCommand("Using the system wallpaper.") { try clearWallpaper() }
        case .status:
            guard let selection else {
                return Reply("Allpaper is running with the system wallpaper.\n\(lockScreenStatus)")
            }
            let state = if wallpaper.paused {
                "Paused"
            } else if wallpaper.isPausedForGaming {
                "Paused for Game Mode on battery"
            } else if wallpaper.isPlaying || lockScreen.active {
                "Playing"
            } else {
                "Idle"
            }
            return Reply("\(state)\n\(selection.path)\n\(lockScreenStatus)")
        case .lockScreenOn, .lockScreenOff:
            do {
                try setLockScreen(request.action == .lockScreenOn)
                return Reply(lockScreenStatus)
            } catch {
                return Reply(error.localizedDescription, success: false)
            }
        case .lockScreenStatus:
            return Reply(lockScreenStatus)
        case .quit:
            return performCommand("Allpaper is quitting.") { try lockScreen.stop() }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { showError(error.localizedDescription) }
    }

    private func performCommand(_ message: String, _ action: () throws -> Void) -> Reply {
        do {
            try action()
            return Reply(message)
        } catch {
            return Reply(error.localizedDescription, success: false)
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Allpaper"
        alert.informativeText = message
        activate()
        alert.runModal()
    }

    private func activate() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
