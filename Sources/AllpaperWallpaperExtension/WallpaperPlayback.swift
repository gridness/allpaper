// SPDX-License-Identifier: MPL-2.0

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

    private var contexts: [Display: CAContext] = [:]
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

    func context(for request: WallpaperRequest) throws -> CAContext {
        let directory = NativeWallpaperFiles.directory(for: request.id)
        guard let url = NativeWallpaperFiles.formats.lazy.map({ NativeWallpaperFiles.media(in: directory, format: $0) })
            .first(where: { FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw RendererError.mediaUnavailable
        }
        let display = Display(number: request.display, preview: request.preview)
        if activeID == request.id, let context = contexts[display], context.layer.frame.size == request.size {
            return context
        }
        let options: [String: Any] = request.display == 0 ? [:] : ["displayId": request.display]
        guard let context = CAContext.makeRemote(options: options), context.contextId != 0 else {
            throw RendererError.contextUnavailable
        }
        if activeID != request.id {
            begin(request.id, file: url)
        }
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: request.size)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.isOpaque = true
        layer.backgroundColor = NSColor.black.cgColor
        layer.contents = lastFrame.flatMap(Self.surface)
        context.layer = layer
        if let movie {
            let otherLayers = contexts.filter { $0.key != display }.values.compactMap(\.layer)
            try movie.present(in: otherLayers + [layer])
        }
        contexts[display] = context
        CATransaction.flush()
        return context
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
                guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                      let (size, transform) = try? await track.load(.naturalSize, .preferredTransform),
                      !Task.isCancelled, activeID == id else { return }
                let bounds = CGRect(origin: .zero, size: size).applying(transform).standardized
                guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return }
                let playback = MoviePlayback(asset: asset, size: bounds.size) { [weak self] in
                    guard self?.activeID == id else { return }
                    self?.announceReady()
                }
                do {
                    try playback.present(in: contexts.values.compactMap(\.layer))
                } catch {
                    return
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
        guard let buffer = Self.makeBuffer(image), let surface = Self.surface(buffer) else { return }
        lastFrame = buffer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for context in contexts.values { context.layer.contents = surface }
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
        contexts.removeAll()
        lastFrame = nil
    }
}

@MainActor
private final class MoviePlayback {
    private let video: LoopingVideo
    private let generator: AVAssetImageGenerator
    private let size: CGSize
    private var sharedContext: CAContext?
    private var readiness: NSKeyValueObservation?

    init(asset: AVURLAsset, size: CGSize, ready: @escaping @MainActor @Sendable () -> Void) {
        self.size = size
        video = LoopingVideo(asset: asset, continuesInBackground: true)
        generator = Self.makeImageGenerator(asset)

        readiness = video.layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in ready() }
        }
    }

    static func makeImageGenerator(_ asset: AVURLAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    func present(in layers: [CALayer]) throws {
        guard let first = layers.first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Use the wallpaper's own render context when the video has one destination.
        // Multiple destinations share a single video layer and playback clock.
        if layers.count == 1, sharedContext == nil {
            guard video.layer.superlayer !== first else { return }
            video.layer.removeFromSuperlayer()
            video.layer.frame = first.bounds
            video.layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            first.addSublayer(video.layer)
#if ALLPAPER_POWER_BENCHMARK
            playbackLog.notice("Mounted video directly in the wallpaper context.")
#endif
            return
        }

        let context: CAContext
        if let sharedContext {
            context = sharedContext
        } else {
            guard let source = CAContext.makeRemote(options: [:]), source.contextId != 0 else {
                throw RendererError.contextUnavailable
            }
            video.layer.removeFromSuperlayer()
            video.layer.autoresizingMask = []
            video.layer.frame = CGRect(origin: .zero, size: size)
            source.layer = video.layer
            sharedContext = source
            context = source
#if ALLPAPER_POWER_BENCHMARK
            playbackLog.notice("Mounted video in a shared context for \(layers.count) destinations.")
#endif
        }
        for layer in layers where layer.sublayers?.contains(where: { $0 is CALayerHost }) != true {
            host(context, in: layer)
        }
    }

    private func host(_ context: CAContext, in layer: CALayer) {
        let host = CALayerHost()
        host.contextId = context.contextId
        host.bounds = context.layer.bounds
        host.position = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        let scale = max(layer.bounds.width / host.bounds.width, layer.bounds.height / host.bounds.height)
        host.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        layer.addSublayer(host)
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
        suspend()
    }
}
