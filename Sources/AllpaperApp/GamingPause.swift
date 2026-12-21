// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Foundation
import IOKit.ps
import notify

@MainActor
final class GamingPause {
    // macOS does not provide a public Game Mode API. gamepolicyd publishes its state here.
    private static let gameModeChanged = "com.apple.system.game_mode_status_changed"
    private var gameModeToken: Int32?
    private var powerSourceToken: Int32?
    private var onChange: (() -> Void)?
    private(set) var isActive = false

    func start(onChange: @escaping () -> Void) {
        guard #available(macOS 14, *), gameModeToken == nil,
              let gameToken = observe(Self.gameModeChanged) else { return }
        guard let powerToken = observe(kIOPSNotifyPowerSource) else {
            notify_cancel(gameToken)
            return
        }
        gameModeToken = gameToken
        powerSourceToken = powerToken
        self.onChange = onChange
        refresh()
    }

    func refresh() {
        // ASVS 2.2.1. Read current state and accept only the system's known enabled value.
        var state: UInt64 = 0
        let active = gameModeToken.map { notify_get_state($0, &state) == NOTIFY_STATUS_OK && state == 1 } == true
            && Self.isOnBattery
        guard isActive != active else { return }
        isActive = active
        onChange?()
    }

    func stop() {
        if let gameModeToken { notify_cancel(gameModeToken) }
        if let powerSourceToken { notify_cancel(powerSourceToken) }
        gameModeToken = nil
        powerSourceToken = nil
        onChange = nil
        isActive = false
    }

    private func observe(_ name: String) -> Int32? {
        var token: Int32 = 0
        let status = notify_register_dispatch(name, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        return status == NOTIFY_STATUS_OK ? token : nil
    }

    private static var isOnBattery: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
    }
}
