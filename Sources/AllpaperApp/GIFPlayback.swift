// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct GIFTimeline: Sendable {
    let frameEnds: [Double]
    let duration: Double

    init(delays: [Double]) {
        var elapsed = 0.0
        frameEnds = delays.map { delay in
            elapsed += delay.isFinite && delay > 0 ? delay : 0.1
            return elapsed
        }
        duration = elapsed
    }

    func phase(at elapsed: Double) -> Double {
        elapsed.truncatingRemainder(dividingBy: duration)
    }

    func frame(at phase: Double) -> Int {
        var lower = 0
        var upper = frameEnds.count - 1
        while lower < upper {
            let middle = (lower + upper) / 2
            if phase < frameEnds[middle] {
                upper = middle
            } else {
                lower = middle + 1
            }
        }
        return lower
    }
}

actor GIFDecoder {
    nonisolated let timeline: GIFTimeline
    nonisolated let firstFrame: CGImage

    private let source: CGImageSource
    private let cache = NSCache<NSNumber, CGImage>()
    private let cacheBudget = 64 * 1024 * 1024

    init(url: URL) throws {
        // ASVS 5.2.1 and 5.2.2. Check the actual GIF container and bound its decoding work.
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard fileSize <= 128 * 1024 * 1024 else { throw MediaError.largeGIF }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier else {
            throw MediaError.invalidGIF
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else { throw MediaError.invalidGIF }
        guard frameCount <= 10_000 else { throw MediaError.largeGIF }

        let canvas = CGImageSourceCopyProperties(source, nil) as? [String: Any]
        if let gif = canvas?[kCGImagePropertyGIFDictionary as String] as? [String: Any],
           let width = gif[kCGImagePropertyGIFCanvasPixelWidth as String] as? Int,
           let height = gif[kCGImagePropertyGIFCanvasPixelHeight as String] as? Int {
            try Self.checkDimensions(width: width, height: height)
        }

        var delays: [Double] = []
        delays.reserveCapacity(frameCount)
        for index in 0..<frameCount {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
                  let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight as String] as? Int else {
                throw MediaError.invalidGIF
            }
            try Self.checkDimensions(width: width, height: height)
            let gif = properties[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            delays.append(gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double ?? 0)
        }
        guard let first = Self.decode(source, index: 0) else { throw MediaError.invalidGIF }

        self.source = source
        timeline = GIFTimeline(delays: delays)
        firstFrame = first
        cache.totalCostLimit = cacheBudget
    }

    func frame(_ index: Int) -> CGImage? {
        if index == 0 { return firstFrame }
        let key = NSNumber(value: index)
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = Self.decode(source, index: index) else { return nil }
        let cost = image.bytesPerRow * image.height
        if cost <= cacheBudget { cache.setObject(image, forKey: key, cost: cost) }
        return image
    }

    private static func checkDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw MediaError.invalidGIF }
        guard width <= 16_777_216 / height else { throw MediaError.largeGIF }
    }

    private static func decode(_ source: CGImageSource, index: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCacheImmediately as String: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, index, options)
    }
}

@MainActor
final class GIFPlayback {
    private let decoder: GIFDecoder
    private let render: (CGImage) -> Void
    private let clock = ContinuousClock()
    private var task: Task<Void, Never>?
    private var startedAt: ContinuousClock.Instant?
    private var pausedPhase = 0.0
    private var displayedIndex = 0

    private(set) var currentFrame: CGImage

    init(decoder: GIFDecoder, render: @escaping (CGImage) -> Void) {
        self.decoder = decoder
        self.render = render
        currentFrame = decoder.firstFrame
    }

    func setPlaying(_ playing: Bool) {
        if playing && startedAt == nil && decoder.timeline.frameEnds.count > 1 {
            let start = clock.now
            startedAt = start
            let phase = pausedPhase
            task = Task { [weak self] in
                await self?.animate(from: start, phase: phase)
            }
        } else if !playing, let start = startedAt {
            pausedPhase = phase(since: start, offset: pausedPhase)
            startedAt = nil
            task?.cancel()
            task = nil
        }
    }

    private func phase(since start: ContinuousClock.Instant, offset: Double) -> Double {
        let elapsed = start.duration(to: clock.now).components
        return decoder.timeline.phase(
            at: offset + Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        )
    }

    private func animate(from start: ContinuousClock.Instant, phase offset: Double) async {
        let timeline = decoder.timeline
        while !Task.isCancelled {
            let now = clock.now
            let currentPhase = phase(since: start, offset: offset)
            let index = timeline.frame(at: currentPhase)
            if index != displayedIndex,
               let image = await decoder.frame(index), !Task.isCancelled {
                show(image, index: index)
            }
            guard !Task.isCancelled else { return }

            // Decode once for every display and prepare the next frame before its source deadline.
            let next = (index + 1) % timeline.frameEnds.count
            let deadline = now + .seconds(timeline.frameEnds[index] - currentPhase)
            let prepared = await decoder.frame(next)
            do {
                try await clock.sleep(until: deadline, tolerance: .milliseconds(1))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            if let prepared, timeline.frame(at: phase(since: start, offset: offset)) == next {
                show(prepared, index: next)
            }
        }
    }

    private func show(_ image: CGImage, index: Int) {
        displayedIndex = index
        currentFrame = image
        render(image)
    }
}
