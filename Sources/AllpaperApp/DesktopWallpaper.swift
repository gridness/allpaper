// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AppKit
import CoreGraphics
import QuartzCore
import notify
#if ALLPAPER_POWER_BENCHMARK
import OSLog
#endif

@MainActor
final class DesktopWallpaper: NSObject, NSWindowDelegate {
    private var surfaces: [CGDirectDisplayID: Surface] = [:]
    private var media: Media?
    private var gif: GIFPlayback?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var displayAwake = hasAwakeDisplay()
    private var systemAwake = true
    private var sessionActive = true
    private var usesNativeRenderer = false
    private let gamingPause = GamingPause()

    var paused = false {
        didSet { updatePlayback() }
    }

    var isPlaying: Bool {
        canPlay && surfaces.values.contains(where: \.visible)
    }

    var isPausedForGaming: Bool { gamingPause.isActive }

    private var playbackPaused: Bool { paused || isPausedForGaming }
    private var canPlay: Bool { !playbackPaused && displayAwake && systemAwake && sessionActive }

    func startObserving() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(reconcileDisplays),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        observe(NSWorkspace.screensDidSleepNotification) {
            $0.displayAwake = false
            $0.notifyNativeDisplayPower()
        }
        observe(NSWorkspace.screensDidWakeNotification) {
            $0.displayAwake = true
            $0.notifyNativeDisplayPower()
        }
        observe(NSWorkspace.willSleepNotification) { $0.systemAwake = false }
        observe(NSWorkspace.didWakeNotification) {
            $0.systemAwake = true
            $0.displayAwake = hasAwakeDisplay()
            $0.gamingPause.refresh()
            $0.notifyNativeDisplayPower()
        }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true }
        gamingPause.start { [weak self] in self?.updatePlayback() }
    }

    private func notifyNativeDisplayPower() {
        let status = notify_post(NativeWallpaperFiles.displayPowerChanged)
#if ALLPAPER_POWER_BENCHMARK
        let awake = displayAwake
        Logger(subsystem: NativeWallpaperFiles.provider, category: "playback")
            .notice("Host display awake: \(awake), notification status: \(status).")
#else
        _ = status
#endif
    }

    private func observe(
        _ name: Notification.Name, update: @escaping @MainActor @Sendable (DesktopWallpaper) -> Void
    ) {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self)
                self.updatePlayback()
            }
        }
        workspaceObservers.append(observer)
    }

    func setMedia(_ newMedia: Media?) {
        gif?.setPlaying(false)
        gif = nil
        let oldSurfaces = surfaces
        surfaces.removeAll()
        media = newMedia
        if case let .gif(decoder) = newMedia {
            gif = GIFPlayback(decoder: decoder) { [weak self] frame in
                self?.render(frame)
            }
        }
        reconcileDisplays()
        for surface in oldSurfaces.values { surface.remove() }
    }

    func useNativeRenderer(_ enabled: Bool) {
        guard usesNativeRenderer != enabled else { return }
        usesNativeRenderer = enabled
        if enabled {
            for surface in surfaces.values { surface.remove() }
            surfaces.removeAll()
            gif?.setPlaying(false)
        } else {
            reconcileDisplays()
        }
    }

    @objc private func reconcileDisplays() {
        guard !usesNativeRenderer, let media else { return }
        var updated: [CGDirectDisplayID: Surface] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let id = number.uint32Value
            if let surface = surfaces.removeValue(forKey: id) {
                surface.resize(to: screen)
                updated[id] = surface
            } else {
                updated[id] = Surface(screen: screen, media: media, frame: gif?.currentFrame, delegate: self)
            }
        }
        for surface in surfaces.values { surface.remove() }
        surfaces = updated
        updatePlayback()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updatePlayback()
    }

    private func updatePlayback() {
        let awake = displayAwake && systemAwake
        for surface in surfaces.values {
            let visible = sessionActive && surface.visible
            surface.updatePlayback(awake: awake, visible: visible, paused: playbackPaused)
            if awake && visible, let frame = gif?.currentFrame { surface.setFrame(frame) }
        }
        gif?.setPlaying(isPlaying)
    }

    private func render(_ frame: CGImage) {
        for surface in surfaces.values where surface.visible {
            surface.setFrame(frame)
        }
    }

    func shutDown() {
        gamingPause.stop()
        setMedia(nil)
        NotificationCenter.default.removeObserver(self)
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }
}

@MainActor
private final class Surface {
    let window: NSWindow
    private let layer: CALayer
    private let video: LoopingVideo?
    private var displayedFrame: CGImage?

    var visible: Bool { window.occlusionState.contains(.visible) }

    init(screen: NSScreen, media: Media, frame: CGImage?, delegate: NSWindowDelegate) {
        switch media {
        case .gif:
            let imageLayer = CALayer()
            imageLayer.contentsGravity = .resizeAspectFill
            imageLayer.contents = frame
            displayedFrame = frame
            layer = imageLayer
            video = nil
        case let .movie(asset):
            let playback = LoopingVideo(asset: asset)
            video = playback
            layer = playback.makeLayer()
        }
        layer.masksToBounds = true
        layer.backgroundColor = NSColor.black.cgColor

        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        layer.frame = view.bounds
        layer.contentsScale = screen.backingScaleFactor
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.orderFrontRegardless()
        window.delegate = delegate
    }

    func resize(to screen: NSScreen) {
        layer.contentsScale = screen.backingScaleFactor
        window.setFrame(screen.frame, display: true)
    }

    func updatePlayback(awake: Bool, visible: Bool, paused: Bool) {
        if awake {
            if visible && paused { video?.prepare() }
            video?.setPlaying(visible && !paused)
        } else {
            video?.suspend()
        }
    }

    func setFrame(_ image: CGImage) {
        guard displayedFrame !== image else { return }
        displayedFrame = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    func remove() {
        video?.suspend()
        window.delegate = nil
        window.close()
    }
}
