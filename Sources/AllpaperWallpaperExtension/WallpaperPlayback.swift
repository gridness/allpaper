// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AppKit
import AVFoundation
import Darwin
import IOSurface
import QuartzCore
import notify
#if ALLPAPER_POWER_BENCHMARK
import OSLog

private let playbackLog = Logger(subsystem: NativeWallpaperFiles.provider, category: "playback")
#endif

@MainActor
final class WallpaperPlayback {
    static let shared = WallpaperPlayback()

    private struct Display: Hashable {
        let number: UInt32
        let preview: Bool
    }

    private final class Surface {
        let context: CAContext
        var handles: Set<UUID>
        var tracksHandles: Bool

        init(context: CAContext, handle: UUID?) {
            self.context = context
            if let handle {
                handles = [handle]
                tracksHandles = true
            } else {
                handles = []
                tracksHandles = false
            }
        }
    }

    private var surfaces: [Display: Surface] = [:]
    private var activeID: UUID?
    private var pending: Task<Void, Never>?
    private var movie: MoviePlayback?
    private var gif: GIFPlayback?
    private var fileWatch: DispatchSourceFileSystemObject?
    private var file: URL?
    private var displayAwake = hasAwakeDisplay()
    private var systemAwake = true
    private var observers: [NSObjectProtocol] = []
    private var displayPowerToken: Int32?
    private var announcedReady = false
    private var lastFrame: CVPixelBuffer?
    private let gamingPause = GamingPause()

    private var awake: Bool { displayAwake && systemAwake }
    private var canPlay: Bool { awake && !gamingPause.isActive }

    private init() {
        observe(NSWorkspace.screensDidSleepNotification) { $0.displayAwake = false }
        observe(NSWorkspace.screensDidWakeNotification) { $0.displayAwake = true }
        observe(NSWorkspace.willSleepNotification) { $0.systemAwake = false }
        observe(NSWorkspace.didWakeNotification) {
            $0.systemAwake = true
            $0.displayAwake = hasAwakeDisplay()
            $0.gamingPause.refresh()
        }
    }

    private func observe(
        _ name: Notification.Name, update: @escaping @MainActor @Sendable (WallpaperPlayback) -> Void
    ) {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.updatePower(update)
            }
        }
        observers.append(observer)
    }

    private func updatePower(_ update: @MainActor (WallpaperPlayback) -> Void) {
        let wasAwake = awake
        update(self)
        guard wasAwake != awake else { return }
        updatePlayback()
#if ALLPAPER_POWER_BENCHMARK
        if let movie {
            let awake = self.awake
            let count = movie.queuedVideoItems
            playbackLog.notice("Wallpaper display awake: \(awake), queued video items: \(count).")
        }
#endif
    }

    private func observeDisplayPower() {
        // The host app receives workspace display events even when the extension does not.
        // ASVS 2.2.1. The signal carries no state. Query Core Graphics on receipt.
        var token: Int32 = 0
        let status = notify_register_dispatch(NativeWallpaperFiles.displayPowerChanged, &token, .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.updatePower {
                    $0.displayAwake = hasAwakeDisplay()
                    if $0.displayAwake {
                        $0.systemAwake = true
                        $0.gamingPause.refresh()
                    }
                }
            }
        }
        if status == NOTIFY_STATUS_OK { displayPowerToken = token }
    }

    func context(for request: WallpaperRequest, handle: UUID?) throws -> CAContext {
        let directory = NativeWallpaperFiles.directory(for: request.id)
        guard let url = NativeWallpaperFiles.formats.lazy.map({ NativeWallpaperFiles.media(in: directory, format: $0) })
            .first(where: { FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw RendererError.mediaUnavailable
        }
        let display = Display(number: request.display, preview: request.preview)
        if activeID == request.id, let surface = surfaces[display],
           surface.context.layer?.frame.size == request.size {
            if let handle {
                removeHandle(handle, except: display)
                surface.handles.insert(handle)
            } else {
                surface.tracksHandles = false
            }
            pruneIdleSurfaces(keeping: display)
            return surface.context
        }
        let options: [String: Any] = request.display == 0 ? [:] : ["displayId": request.display]
        guard let context = CAContext.makeRemote(options: options), context.contextId != 0 else {
            throw RendererError.contextUnavailable
        }
        if activeID != request.id {
            begin(request.id, file: url)
        }
        if let handle {
            removeHandle(handle, except: nil)
        }
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: request.size)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.isOpaque = true
        layer.backgroundColor = NSColor.black.cgColor
        layer.contents = lastFrame.flatMap(Self.surface)
        context.layer = layer
        let previous = surfaces[display]
        surfaces[display] = Surface(context: context, handle: handle)
        movie?.attach(to: layer)
        if let previous { release(previous) }
        pruneIdleSurfaces(keeping: display)
        CATransaction.flush()
        return context
    }

    func invalidate(handle: UUID) {
        for (display, surface) in surfaces where surface.handles.remove(handle) != nil {
            // WallpaperAgent can drop its desktop context while acquiring the lock-screen view.
            // Keep the last context alive across a single-display handoff so playback does not reset,
            // while releasing disconnected displays or closed previews immediately.
            if surface.tracksHandles, surface.handles.isEmpty, surfaces.count > 1 {
                surfaces.removeValue(forKey: display)
                release(surface)
                CATransaction.flush()
            }
            break
        }
    }

    private func removeHandle(_ handle: UUID, except kept: Display?) {
        for (display, surface) in surfaces where display != kept {
            surface.handles.remove(handle)
        }
    }

    private func pruneIdleSurfaces(keeping kept: Display) {
        var pruned = false
        for (display, surface) in surfaces where display != kept && surface.tracksHandles && surface.handles.isEmpty {
            surfaces.removeValue(forKey: display)
            release(surface)
            pruned = true
        }
        if pruned { CATransaction.flush() }
    }

    private func release(_ surface: Surface) {
        if let layer = surface.context.layer {
            movie?.detach(from: layer)
        }
        surface.context.layer = nil
    }

    private func begin(_ id: UUID, file: URL) {
        stop()
        activeID = id
        self.file = file
        announcedReady = false
        observeDisplayPower()
        displayAwake = hasAwakeDisplay()
        watch(file, id: id)
        gamingPause.start { [weak self] in self?.updatePlayback() }
        updatePlayback()
    }

    private func loadIfNeeded() {
        guard awake, pending == nil, movie == nil, gif == nil, lastFrame == nil,
              let file, let id = activeID else { return }
        pending = Task { [self] in
            defer {
                if !Task.isCancelled { pending = nil }
            }
            guard let media = try? await Media.load(file), !Task.isCancelled, activeID == id else { return }
            switch media {
            case .gif(let decoder):
                let playback = GIFPlayback(decoder: decoder) { [weak self] frame in self?.publishImage(frame) }
                gif = playback
                publishImage(decoder.firstFrame)
                playback.setPlaying(canPlay)
            case .movie(let asset):
#if ALLPAPER_POWER_BENCHMARK
                // Render the first frame of the same movie through the native wallpaper context.
                let marker = NativeWallpaperFiles.stillMarker(in: file.deletingLastPathComponent())
                if FileManager.default.fileExists(atPath: marker.path) {
                    let generator = MoviePlayback.makeImageGenerator(asset)
                    guard let image = try? await generator.image(at: .zero).image,
                          !Task.isCancelled, activeID == id else { return }
                    publishImage(image)
                    return
                }
#endif
                let playback = MoviePlayback(asset: asset) { [weak self] in
                    guard self?.activeID == id else { return }
                    self?.announceReady()
                }
                for surface in surfaces.values {
                    if let layer = surface.context.layer {
                        playback.attach(to: layer)
                    }
                }
                movie = playback
                playback.setPlaying(canPlay)
            }
        }
    }

    func snapshot() async -> IOSurfaceRef? {
        if awake, let movie, let image = await movie.snapshot(), self.movie === movie, awake,
           let buffer = Self.makeBuffer(image) {
            lastFrame = buffer
        }
        return lastFrame.flatMap(Self.surface)
    }

    private func publishImage(_ image: CGImage) {
        guard let buffer = Self.makeBuffer(image), let ioSurface = Self.surface(buffer) else { return }
        lastFrame = buffer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for surface in surfaces.values { surface.context.layer?.contents = ioSurface }
        CATransaction.commit()
        announceReady()
    }

    private static func makeBuffer(_ image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            nil, image.width, image.height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            return nil
        }
        // ASVS 1.4.3. Release the locked storage on every exit.
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return buffer
    }

    private static func surface(_ buffer: CVPixelBuffer) -> IOSurfaceRef? {
        CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue()
    }

    private func announceReady() {
        guard !announcedReady, let activeID else { return }
        CATransaction.flush()
        DistributedNotificationCenter.default().postNotificationName(
            NativeWallpaperFiles.ready(for: activeID), object: nil, userInfo: nil, deliverImmediately: true
        )
        announcedReady = true
    }

    private func updatePlayback() {
        if awake {
            loadIfNeeded()
        } else {
            pending?.cancel()
            pending = nil
        }
        gif?.setPlaying(canPlay)
        if awake {
            movie?.setPlaying(canPlay)
        } else {
            movie?.suspend()
        }
    }

    private func watch(_ url: URL, id: UUID) {
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.delete, .rename], queue: .main
        )
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard self?.activeID == id else { return }
                self?.stop()
            }
        }
        fileWatch = source
        source.resume()
    }

    private func stop() {
        gamingPause.stop()
        if let displayPowerToken { notify_cancel(displayPowerToken) }
        displayPowerToken = nil
        pending?.cancel()
        pending = nil
        movie?.stop()
        movie = nil
        gif?.setPlaying(false)
        gif = nil
        fileWatch?.cancel()
        fileWatch = nil
        file = nil
        activeID = nil
        for surface in surfaces.values {
            surface.context.layer = nil
        }
        surfaces.removeAll()
        lastFrame = nil
    }
}

@MainActor
private final class MoviePlayback {
    private let video: LoopingVideo
    private let generator: AVAssetImageGenerator
    private let onReady: @MainActor @Sendable () -> Void
    private var playerLayers: [AVPlayerLayer] = []
    private weak var observedLayer: AVPlayerLayer?
    private var readiness: NSKeyValueObservation?
    private var readyNotified = false

    init(asset: AVURLAsset, ready: @escaping @MainActor @Sendable () -> Void) {
        video = LoopingVideo(asset: asset, continuesInBackground: true)
        generator = Self.makeImageGenerator(asset)
        onReady = ready
    }

    static func makeImageGenerator(_ asset: AVURLAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    func attach(to layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Give each wallpaper context its own AVPlayerLayer backed by the single
        // AVQueuePlayer so displays share one hardware decoder and playback clock
        // without multi-hosting one CAContext across displays.
        if let existing = layer.sublayers?.first(where: { $0 is AVPlayerLayer }) as? AVPlayerLayer {
            observeReadinessIfNeeded(existing)
            return
        }
        let videoLayer = video.makeLayer()
        videoLayer.frame = layer.bounds
        videoLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.addSublayer(videoLayer)
        playerLayers.append(videoLayer)
        observeReadinessIfNeeded(videoLayer)
#if ALLPAPER_POWER_BENCHMARK
        let count = playerLayers.count
        playbackLog.notice("Mounted video directly in wallpaper context (\(count) active destination(s)).")
#endif
    }

    func detach(from layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let removed = layer.sublayers?.compactMap { $0 as? AVPlayerLayer } ?? []
        guard !removed.isEmpty else { return }
        var observedRemoved = false
        for videoLayer in removed {
            if videoLayer === observedLayer { observedRemoved = true }
            videoLayer.player = nil
            videoLayer.removeFromSuperlayer()
            playerLayers.removeAll { $0 === videoLayer }
        }
        if observedRemoved {
            readiness?.invalidate()
            readiness = nil
            observedLayer = nil
            if let fallback = playerLayers.first {
                observeReadinessIfNeeded(fallback)
            }
        }
#if ALLPAPER_POWER_BENCHMARK
        let count = playerLayers.count
        playbackLog.notice("Detached wallpaper video context (\(count) active destination(s)).")
#endif
    }

    private func observeReadinessIfNeeded(_ videoLayer: AVPlayerLayer) {
        guard !readyNotified, readiness == nil else { return }
        observedLayer = videoLayer
        readiness = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.readyNotified else { return }
                self.readyNotified = true
                self.readiness?.invalidate()
                self.readiness = nil
                self.observedLayer = nil
                self.onReady()
            }
        }
    }

    func setPlaying(_ playing: Bool) {
        if !playing { video.prepare() }
        video.setPlaying(playing)
    }

#if ALLPAPER_POWER_BENCHMARK
    var queuedVideoItems: Int { video.queuedVideoItems }
#endif

    func suspend() {
        video.suspend()
        generator.cancelAllCGImageGeneration()
    }

    func snapshot() async -> CGImage? {
        let time = video.currentTime
        guard time.isNumeric else { return nil }
        return try? await generator.image(at: time).image
    }

    func stop() {
        readiness?.invalidate()
        readiness = nil
        observedLayer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for videoLayer in playerLayers {
            videoLayer.player = nil
            videoLayer.removeFromSuperlayer()
        }
        playerLayers.removeAll()
        CATransaction.commit()
        suspend()
    }
}
