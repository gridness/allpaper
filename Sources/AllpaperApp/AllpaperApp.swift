// SPDX-License-Identifier: MPL-2.0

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
    private let preferences = UserDefaults.standard
    private let pathKey = "wallpaperPath"
    private let pauseKey = "wallpaperPaused"
    private var selection: URL?
    private var changeID = 0
    private var server: ControlServer?
    private var statusItem: NSStatusItem?
    private var pauseItem: NSMenuItem?
    private var clearItem: NSMenuItem?
    private var openPanel: NSOpenPanel?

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

        installMenu()
        wallpaper.paused = preferences.bool(forKey: pauseKey)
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
        let clear = NSMenuItem(title: "Use System Wallpaper", action: #selector(clearWallpaper), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit Allpaper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in [choose, pause, clear] {
            item.target = self
            menu.addItem(item)
        }
        quit.target = NSApp
        menu.addItem(.separator())
        menu.addItem(quit)
        status.menu = menu
        statusItem = status
        pauseItem = pause
        clearItem = clear
        updateMenu()
    }

    private func updateMenu() {
        pauseItem?.title = wallpaper.paused ? "Resume" : "Pause"
        pauseItem?.isEnabled = selection != nil
        clearItem?.isEnabled = selection != nil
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

    @objc private func togglePause() { setPaused(!wallpaper.paused) }

    private func setPaused(_ paused: Bool) {
        wallpaper.paused = paused
        preferences.set(paused, forKey: pauseKey)
        updateMenu()
    }

    @objc private func clearWallpaper() {
        changeID += 1
        wallpaper.setMedia(nil)
        selection = nil
        preferences.removeObject(forKey: pathKey)
        setPaused(false)
    }

    private func setWallpaper(_ url: URL) async throws {
        changeID += 1
        let change = changeID
        let media = try await Media.load(url)
        guard change == changeID else { throw CancellationError() }
        wallpaper.setMedia(media)
        selection = url
        preferences.set(url.path, forKey: pathKey)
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
            setPaused(paused)
            return Reply(paused ? "Wallpaper paused." : "Wallpaper resumed.")
        case .clear:
            clearWallpaper()
            return Reply("Using the system wallpaper.")
        case .status:
            guard let selection else { return Reply("Allpaper is running with the system wallpaper.") }
            let state = wallpaper.paused ? "Paused" : (wallpaper.isPlaying ? "Playing" : "Idle")
            return Reply("\(state)\n\(selection.path)")
        case .quit:
            return Reply("Allpaper is quitting.")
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
