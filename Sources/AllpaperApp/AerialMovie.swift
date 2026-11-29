// SPDX-License-Identifier: MPL-2.0

import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

enum AerialMovie {
    private static let frameRate: Int32 = 30
    private static let duration = CMTime(seconds: 60, preferredTimescale: frameRate)

    static func prepare(_ media: Media, in directory: URL, temporal: Bool) async throws {
        let clip = directory.appendingPathComponent("clip.mov")
        switch media {
        case .movie(let asset):
            try await encodeMovie(asset, to: clip, temporal: temporal)
        case .gif(let decoder):
            try await encodeGIF(decoder, to: clip, temporal: temporal)
        }
        let movie = directory.appendingPathComponent("wallpaper.mov")
        try await repeatClip(clip, to: movie)
        if temporal {
            let bytes = try Data(contentsOf: movie, options: .mappedIfSafe)
            guard ["tscl", "tsas", "csgm", "sgpd"].allSatisfy({ bytes.range(of: Data($0.utf8)) != nil }) else {
                throw LockScreenError.encoding("The HEVC encoder did not produce the temporal layers macOS 27 needs.")
            }
        }

        let asset = AVURLAsset(url: movie)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.appliesPreferredTrackTransform = true
        let image = try await generator.image(at: .zero).image
        let url = directory.appendingPathComponent("wallpaper.png")
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw LockScreenError.encoding("Could not create the preview image.") }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else {
            throw LockScreenError.encoding("Could not save the preview image.")
        }
    }

    private static func encodeMovie(_ asset: AVURLAsset, to url: URL, temporal: Bool) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError.invalidMovie
        }
        let (naturalSize, transform, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
        let frame = CGRect(origin: .zero, size: naturalSize).applying(transform).standardized
        let size = try outputSize(frame.size)
        let clip = AVMutableComposition()
        guard let video = clip.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MediaError.invalidMovie }
        let length = CMTimeMinimum(range.duration, Self.duration)
        guard length.seconds.isFinite, length.seconds > 0 else { throw MediaError.invalidMovie }
        let clipRange = CMTimeRange(start: .zero, duration: length)
        try video.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: track, at: .zero)

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        let scale = CGAffineTransform(scaleX: size.width / frame.width, y: size.height / frame.height)
        layer.setTransform(
            transform.concatenating(CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
                .concatenating(scale),
            at: .zero
        )
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = clipRange
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: frameRate)

        let reader = try AVAssetReader(asset: clip)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [video], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: temporal
                ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.videoComposition = composition
        guard reader.canAdd(output) else { throw MediaError.invalidMovie }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MediaError.invalidMovie }
        defer { if reader.status == .reading { reader.cancelReading() } }

        let (writer, input) = try makeWriter(to: url, size: size, temporal: temporal)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        while let sample = output.copyNextSampleBuffer() {
            try await waitUntilReady(input, writer: writer)
            guard input.append(sample) else { throw writer.error ?? MediaError.invalidMovie }
        }
        guard reader.status == .completed else { throw reader.error ?? MediaError.invalidMovie }
        try await finish(input, writer: writer, duration: length)
    }

    private static func encodeGIF(_ decoder: GIFDecoder, to url: URL, temporal: Bool) async throws {
        let first = decoder.firstFrame
        let size = try outputSize(CGSize(width: first.width, height: first.height))
        let (writer, input) = try makeWriter(to: url, size: size, temporal: temporal)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        let timeline = decoder.timeline
        let count = Int((min(timeline.duration, duration.seconds) * Double(frameRate)).rounded())
        let frames = max(1, min(count, Int(duration.value)))
        var previousIndex: Int?
        var buffer: CVPixelBuffer?
        for index in 0..<frames {
            try await waitUntilReady(input, writer: writer)
            let time = CMTime(value: Int64(index), timescale: frameRate)
            let frame = timeline.frame(at: time.seconds)
            if frame != previousIndex {
                guard let pool = adaptor.pixelBufferPool, let image = await decoder.frame(frame) else {
                    throw MediaError.invalidGIF
                }
                buffer = try draw(image, in: pool, size: size)
                previousIndex = frame
            }
            guard let buffer, adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? MediaError.invalidGIF
            }
        }
        try await finish(input, writer: writer, duration: CMTime(value: Int64(frames), timescale: frameRate))
    }

    private static func outputSize(_ size: CGSize) throws -> CGSize {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw LockScreenError.encoding("The wallpaper has invalid dimensions.")
        }
        let scale = min(1, 1920 / size.width, 1080 / size.height)
        let width = max(16, floor(size.width * scale / 2) * 2)
        let height = max(16, floor(size.height * scale / 2) * 2)
        return CGSize(width: width, height: height)
    }

    private static func makeWriter(
        to url: URL, size: CGSize, temporal: Bool
    ) throws -> (AVAssetWriter, AVAssetWriterInput) {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: 4_000_000,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: 60,
        ]
        if temporal {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            compression[AVVideoAllowFrameReorderingKey] = true
            compression[kVTCompressionPropertyKey_AllowOpenGOP as String] = false
            compression[kVTCompressionPropertyKey_BaseLayerFrameRate as String] = Double(frameRate) / 2
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: temporal ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        guard writer.canAdd(input) else { throw LockScreenError.encoding("The video encoder is unavailable.") }
        writer.add(input)
        return (writer, input)
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        try Task.checkCancellation()
        if writer.status == .unknown {
            guard writer.startWriting() else {
                throw writer.error ?? LockScreenError.encoding("The video encoder could not start.")
            }
            writer.startSession(atSourceTime: .zero)
        }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while writer.status == .writing && !input.isReadyForMoreMediaData && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        guard writer.status == .writing, input.isReadyForMoreMediaData else {
            throw writer.error ?? LockScreenError.encoding("The video encoder stopped accepting frames.")
        }
    }

    private static func finish(_ input: AVAssetWriterInput, writer: AVAssetWriter, duration: CMTime) async throws {
        writer.endSession(atSourceTime: duration)
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? LockScreenError.encoding("The encoder could not finish the movie.")
        }
        try Task.checkCancellation()
    }

    private static func draw(_ image: CGImage, in pool: CVPixelBufferPool, size: CGSize) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw MediaError.invalidGIF }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap
        ) else { throw MediaError.invalidGIF }
        let rect = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return buffer
    }

    private static func repeatClip(_ clip: URL, to url: URL) async throws {
        let asset = AVURLAsset(url: clip)
        let composition = AVMutableComposition()
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MediaError.invalidMovie }
        let range = try await track.load(.timeRange)
        guard range.duration.seconds.isFinite, range.duration.value > 0 else { throw MediaError.invalidMovie }
        var time = CMTime.zero
        while time < duration {
            try Task.checkCancellation()
            let remaining = CMTimeSubtract(duration, time)
            let length = min(range.duration, remaining)
            try video.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: track, at: time)
            time = CMTimeAdd(time, length)
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw MediaError.invalidMovie }
        if #available(macOS 15, *) {
            try await exporter.export(to: url, as: .mov)
        }
    }
}
