// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AVFoundation
import CoreGraphics

func hasAwakeDisplay() -> Bool {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return false }
    var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return false }
    return displays.prefix(Int(count)).contains { CGDisplayIsAsleep($0) == 0 }
}

@MainActor
final class LoopingVideo {
    private let asset: AVURLAsset
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var resumeTime = CMTime.zero
    private var seek: Task<Void, Never>?
    private var playing = false

    init(asset: AVURLAsset, continuesInBackground: Bool = false) {
        self.asset = asset
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        if continuesInBackground { player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible }
    }

    func makeLayer() -> AVPlayerLayer {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        return layer
    }

    var currentTime: CMTime { player.currentTime() }

#if ALLPAPER_POWER_BENCHMARK
    var queuedVideoItems: Int { player.items().count }
#endif

    func prepare() {
        guard looper == nil else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        if resumeTime > .zero {
            seek = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                _ = await player.seek(to: resumeTime, toleranceBefore: .zero, toleranceAfter: .zero)
                guard !Task.isCancelled else { return }
                seek = nil
                if playing { player.playImmediately(atRate: 1) }
            }
        }
    }

    func setPlaying(_ playing: Bool) {
        guard self.playing != playing else { return }
        self.playing = playing
        guard playing else {
            player.pause()
            player.cancelPendingPrerolls()
            return
        }

        prepare()
        if seek == nil { player.playImmediately(atRate: 1) }
    }

    func suspend() {
        setPlaying(false)
        guard let looper else { return }
        // A paused queue can still preroll. Empty the queue during display sleep.
        if seek == nil, currentTime.isNumeric { resumeTime = currentTime }
        seek?.cancel()
        seek = nil
        player.currentItem?.cancelPendingSeeks()
        looper.disableLooping()
        player.removeAllItems()
        self.looper = nil
    }
}
