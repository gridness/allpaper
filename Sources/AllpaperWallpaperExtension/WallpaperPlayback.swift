// SPDX-License-Identifier: MPL-2.0

import AppKit
import AVFoundation
import CoreImage
import Darwin
import IOSurface
import ImageIO
import QuartzCore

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
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var timer: Timer?
    private var gif: GIFPlayback?
    private var retainedBuffers: [CVPixelBuffer] = []
    private var fileWatch: DispatchSourceFileSystemObject?
    private var awake = true
    private var observers: [NSObjectProtocol] = []
    private var announcedReady = false
    private var imageTransform = CGAffineTransform.identity
    private lazy var imageContext = CIContext()
    private(set) var lastFrame: IOSurfaceRef?

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, awake) in [
            (NSWorkspace.screensDidSleepNotification, false), (NSWorkspace.screensDidWakeNotification, true)
        ] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setAwake(awake) }
            })
        }
    }

    func context(for request: WallpaperRequest) throws -> CAContext {
        let directory = NativeWallpaperFiles.directory(for: request.id)
        guard let url = NativeWallpaperFiles.formats.lazy.map({ NativeWallpaperFiles.media(in: directory, format: $0) })
            .first(where: { FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw RendererError.mediaUnavailable
        }
        if activeID != request.id {
            begin(request.id, file: url)
        }
        let display = Display(number: request.display, preview: request.preview)
        if let context = contexts[display], context.layer.frame.size == request.size {
            return context
        }
        let options: [String: Any] = request.display == 0 ? [:] : ["displayId": request.display]
        guard let context = CAContext.makeRemote(options: options), context.contextId != 0 else {
            throw RendererError.contextUnavailable
        }
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: request.size)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.backgroundColor = NSColor.black.cgColor
        layer.contents = lastFrame
        context.layer = layer
        contexts[display] = context
        CATransaction.flush()
        return context
    }

    private func begin(_ id: UUID, file: URL) {
        stop()
        activeID = id
        announcedReady = false
        watch(file, id: id)
        pending = Task { [self] in
            guard let media = try? await Media.load(file), !Task.isCancelled, activeID == id else { return }
            switch media {
            case .gif(let decoder):
                let playback = GIFPlayback(decoder: decoder) { [weak self] frame in self?.publishImage(frame) }
                gif = playback
                publishImage(decoder.firstFrame)
                playback.setPlaying(awake)
            case .movie(let asset):
                let track = try? await asset.loadTracks(withMediaType: .video).first
                let transform = try? await track?.load(.preferredTransform)
                guard !Task.isCancelled, activeID == id else { return }
                imageTransform = transform ?? .identity
                let player = AVQueuePlayer()
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
                self.player = player
                prepareOutputs(player)
                if awake { player.playImmediately(atRate: 1) }
                startTimer()
            }
        }
    }

    private func startTimer() {
        guard awake, timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishMovieFrame() }
        }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func prepareOutputs(_ player: AVQueuePlayer) {
        for item in player.items() where item.outputs.isEmpty {
            item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
            ]))
        }
    }

    private func publishMovieFrame() {
        guard let player else { return }
        prepareOutputs(player)
        guard let output = player.currentItem?.outputs.first as? AVPlayerItemVideoOutput else { return }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard time.isNumeric, output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        if imageTransform.isIdentity {
            publishBuffer(buffer)
        } else {
            let image = CIImage(cvPixelBuffer: buffer).transformed(by: imageTransform)
            if let frame = imageContext.createCGImage(image, from: image.extent) { publishImage(frame) }
        }
    }

    private func publishImage(_ image: CGImage) {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            nil, image.width, image.height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap
        )
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context?.setFillColor(CGColor(gray: 0, alpha: 1))
        context?.fill(rect)
        context?.draw(image, in: rect)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if context != nil { publishBuffer(buffer) }
    }

    private func publishBuffer(_ buffer: CVPixelBuffer) {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return }
        retainedBuffers.append(buffer)
        if retainedBuffers.count > 4 { retainedBuffers.removeFirst() }
        lastFrame = surface
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for context in contexts.values { context.layer.contents = surface }
        CATransaction.commit()
        if !announcedReady, let activeID {
            CATransaction.flush()
            DistributedNotificationCenter.default().postNotificationName(
                NativeWallpaperFiles.ready(for: activeID), object: nil, userInfo: nil, deliverImmediately: true
            )
            announcedReady = true
        }
    }

    private func setAwake(_ awake: Bool) {
        self.awake = awake
        gif?.setPlaying(awake)
        if awake, let player {
            player.playImmediately(atRate: 1)
            startTimer()
        } else {
            timer?.invalidate()
            timer = nil
            player?.pause()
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
        pending?.cancel()
        pending = nil
        timer?.invalidate()
        timer = nil
        player?.pause()
        looper?.disableLooping()
        player?.removeAllItems()
        player = nil
        looper = nil
        gif?.setPlaying(false)
        gif = nil
        fileWatch?.cancel()
        fileWatch = nil
        activeID = nil
        contexts.removeAll()
        lastFrame = nil
        retainedBuffers.removeAll()
    }
}
