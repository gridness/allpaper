// SPDX-License-Identifier: MPL-2.0

import AppKit
import AVFoundation
import CoreGraphics
import QuartzCore

@MainActor
final class DesktopWallpaper: NSObject, NSWindowDelegate {
    private var surfaces: [CGDirectDisplayID: Surface] = [:]
    private var media: Media?
    private var gif: GIFPlayback?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var displayAwake = true
    private var systemAwake = true
    private var sessionActive = true
    private var usesNativeRenderer = false

    var paused = false {
        didSet { updatePlayback() }
    }

    var isPlaying: Bool {
        canPlay && surfaces.values.contains(where: \.visible)
    }

    private var canPlay: Bool { !paused && displayAwake && systemAwake && sessionActive }

    func startObserving() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(reconcileDisplays),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        observe(NSWorkspace.screensDidSleepNotification) { $0.displayAwake = false }
        observe(NSWorkspace.screensDidWakeNotification) { $0.displayAwake = true }
        observe(NSWorkspace.willSleepNotification) { $0.systemAwake = false }
        observe(NSWorkspace.didWakeNotification) { $0.systemAwake = true }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true }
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
        let playing = canPlay
        for surface in surfaces.values {
            surface.setPlaying(playing && surface.visible)
            if let frame = gif?.currentFrame, surface.visible { surface.setFrame(frame) }
        }
        gif?.setPlaying(isPlaying)
    }

    private func render(_ frame: CGImage) {
        for surface in surfaces.values where surface.visible {
            surface.setFrame(frame)
        }
    }

    func shutDown() {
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
    private let player: AVQueuePlayer?
    private let looper: AVPlayerLooper?
    private var playing = false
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
            player = nil
            looper = nil
        case let .movie(asset):
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.preventsDisplaySleepDuringVideoPlayback = false
            player = queue
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(asset: asset))
            let videoLayer = AVPlayerLayer(player: queue)
            videoLayer.videoGravity = .resizeAspectFill
            layer = videoLayer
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

    func setPlaying(_ newValue: Bool) {
        guard let player, playing != newValue else { return }
        playing = newValue
        if playing {
            player.play()
        } else {
            player.pause()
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
        setPlaying(false)
        looper?.disableLooping()
        player?.removeAllItems()
        window.delegate = nil
        window.close()
    }
}
