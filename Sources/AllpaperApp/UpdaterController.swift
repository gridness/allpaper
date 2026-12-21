// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AppKit
import Combine
import Foundation
import Sparkle

/// Wraps Sparkle 2 (`SPUStandardUpdaterController`) for the Allpaper menu bar app.
/// Stays dormant when launched outside a signed `.app` bundle (for example via `swift run`).
@MainActor
final class UpdaterController {
    private let controller: SPUStandardUpdaterController?
    private var cancellable: AnyCancellable?

    var onStateChange: (() -> Void)?
    private(set) var canCheckForUpdates = false

    var isAvailable: Bool {
        controller != nil
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            guard let updater = controller?.updater else { return }
            if updater.automaticallyChecksForUpdates != newValue {
                updater.automaticallyChecksForUpdates = newValue
                onStateChange?()
            }
        }
    }

    init() {
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            self.controller = nil
            return
        }
        let standard = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = standard
        self.canCheckForUpdates = standard.updater.canCheckForUpdates
        self.cancellable = standard.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                self.canCheckForUpdates = value
                self.onStateChange?()
            }
    }

    func checkForUpdates() {
        guard let controller else { return }
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        controller.checkForUpdates(nil)
    }
}
