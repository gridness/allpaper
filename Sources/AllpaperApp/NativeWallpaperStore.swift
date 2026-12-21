// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Foundation

@MainActor
struct NativeWallpaperStore {
    private struct Recovery: Codable {
        let id: UUID
        let original: Data
    }

    static let extensionPath = "Contents/Extensions/AllpaperWallpaperExtension.appex"
    private static let launchServices =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    private let provider = NativeWallpaperFiles.provider
    private let files = FileManager.default
    private let index = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    private var journal: URL { NativeWallpaperFiles.support.appendingPathComponent("native-recovery.plist") }

    func install(_ id: UUID) throws {
        try restore()
        try register()
        let original = try Data(contentsOf: index)
        var selection = try AerialSelection(data: original)
        try selection.apply(id, provider: provider)
        let backup = Recovery(id: id, original: original)
        try PropertyListEncoder().encode(backup).write(to: journal, options: .atomic)
        try replaceIndex(original: original, with: selection.encoded())
        try reload()
    }

    func restore() throws {
        guard files.fileExists(atPath: journal.path) else { return }
        let backup = try PropertyListDecoder().decode(Recovery.self, from: Data(contentsOf: journal))
        let original = try AerialSelection(data: backup.original)
        let current = try Data(contentsOf: index)
        var selection = try AerialSelection(data: current)
        if try selection.restore(backup.id, from: original, provider: provider) {
            try replaceIndex(original: current, with: selection.encoded())
            try reload()
        }
        guard try !AerialSelection(data: Data(contentsOf: index)).selects(backup.id, provider: provider) else {
            throw LockScreenError.changed
        }
        let directory = NativeWallpaperFiles.directory(for: backup.id)
        if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
        try files.removeItem(at: journal)
    }

    func removeAbandonedMedia() throws {
        let parent = NativeWallpaperFiles.mediaDirectory
        guard files.fileExists(atPath: parent.path) else { return }
        for url in try files.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            where UUID(uuidString: url.lastPathComponent) != nil {
            try files.removeItem(at: url)
        }
    }

    private func replaceIndex(original: Data, with replacement: Data) throws {
        guard try Data(contentsOf: index) == original else { throw LockScreenError.changed }
        try replacement.write(to: index, options: .atomic)
    }

    private func register() throws {
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let renderer = app.appendingPathComponent(Self.extensionPath)
        guard Bundle(url: renderer)?.bundleIdentifier == provider else { throw LockScreenError.rendererUnavailable }
        try run(Self.launchServices, ["-f", app.path])
        try run("/usr/bin/pluginkit", ["-a", renderer.path])
    }

    private func reload() throws {
        try run("/usr/bin/killall", ["-u", NSUserName(), "WallpaperAgent"], allowedStatuses: [0, 1])
    }

    private func run(_ executable: String, _ arguments: [String], allowedStatuses: Set<Int32> = [0]) throws {
        // ASVS 1.2.5. Launch fixed system executables with separate arguments.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard allowedStatuses.contains(process.terminationStatus) else { throw LockScreenError.rendererUnavailable }
    }
}
