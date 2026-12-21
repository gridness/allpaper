// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AVFoundation
import Foundation

enum Media: Sendable {
    case gif(GIFDecoder)
    case movie(AVURLAsset)

    static func load(_ url: URL) async throws -> Self {
        // ASVS 2.2.1. Only a user-selected, readable local media file can reach a decoder.
        let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
        guard url.isFileURL, properties?.isRegularFile == true, properties?.isReadable == true else {
            throw MediaError.unreadable
        }
        switch url.pathExtension.lowercased() {
        case "gif":
            return .gif(try await Task.detached(priority: .userInitiated) { try GIFDecoder(url: url) }.value)
        case "mp4", "mov":
            let asset = AVURLAsset(url: url, options: [
                AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            ])
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard playable, duration.seconds.isFinite, duration.seconds > 0, !tracks.isEmpty else {
                throw MediaError.invalidMovie
            }
            return .movie(asset)
        default:
            throw MediaError.unsupported
        }
    }
}

enum MediaError: LocalizedError {
    case unreadable, unsupported, invalidGIF, largeGIF, invalidMovie

    var errorDescription: String? {
        switch self {
        case .unreadable: "Choose a readable local file."
        case .unsupported: "Choose a GIF, MP4, or MOV file."
        case .invalidGIF: "Allpaper could not read this GIF."
        case .largeGIF: "The GIF exceeds Allpaper’s size, frame-count, or pixel limit."
        case .invalidMovie: "The file does not contain a playable video track."
        }
    }
}
