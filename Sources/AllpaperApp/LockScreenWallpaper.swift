// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Foundation

@MainActor
final class LockScreenWallpaper {
    private let store = NativeWallpaperStore()
    private var preparation: Task<Void, Never>?
    private var stagedID: UUID?
    private var failure: String?
    private(set) var active = false
    var statusDidChange: (() -> Void)?
    var isPreparingOrApplied: Bool { preparation != nil || active }

    static var supported: Bool {
        [26, 27].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
            && Bundle(url: Bundle.main.bundleURL.appendingPathComponent(NativeWallpaperStore.extensionPath))?
                .bundleIdentifier == NativeWallpaperFiles.provider
    }

    var status: String {
        if let failure { return failure }
        if preparation != nil { return "Preparing wallpaper." }
        return active ? "Wallpaper applied." : "Waiting for a playing wallpaper."
    }

    func recover() throws {
        guard #available(macOS 26, *) else { return }
        let legacy = LegacyAerialStore()
        try legacy.restore()
        try legacy.removeAbandonedStaging()
        try store.restore()
        try store.removeAbandonedMedia()
    }

    func start(_ url: URL) {
        guard Self.supported else { return }
        let id = UUID()
        stagedID = id
        failure = nil
        let directory = NativeWallpaperFiles.directory(for: id)
        preparation = Task {
            var installed = false
            defer {
                if !installed { try? FileManager.default.removeItem(at: directory) }
                if stagedID == id {
                    preparation = nil
                    stagedID = nil
                    statusDidChange?()
                }
            }

            do {
                try await Task.detached(priority: .utility) {
                    let format = url.pathExtension.lowercased()
                    guard NativeWallpaperFiles.formats.contains(format) else { throw MediaError.unsupported }
                    try FileManager.default.createDirectory(
                        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
                    )
                    try FileManager.default.copyItem(
                        at: url.resolvingSymlinksInPath(),
                        to: NativeWallpaperFiles.media(in: directory, format: format)
                    )
#if ALLPAPER_POWER_BENCHMARK
                    if url.deletingPathExtension().lastPathComponent == NativeWallpaperFiles.stillFixtureName {
                        try Data().write(to: NativeWallpaperFiles.stillMarker(in: directory), options: .atomic)
                    }
#endif
                }.value
                try Task.checkCancellation()
                let readiness = RendererReadiness(id)
                defer { readiness.cancel() }
                try store.install(id)
                try await readiness.wait()
                try Task.checkCancellation()
                installed = true
                active = true
            } catch {
                guard stagedID == id else { return }
                failure = error.localizedDescription
                do {
                    try store.restore()
                } catch {
                    // Leave the media available if the recovery record still needs it.
                    installed = true
                    failure = error.localizedDescription
                }
            }
        }
    }

    func stop() throws {
        preparation?.cancel()
        preparation = nil
        stagedID = nil
        failure = nil
        if #available(macOS 26, *) { try store.restore() }
        if active {
            active = false
            statusDidChange?()
        }
    }
}

@MainActor
private final class RendererReadiness {
    private let center = DistributedNotificationCenter.default()
    private var token: NSObjectProtocol?
    private var ready = false

    init(_ id: UUID) {
        token = center.addObserver(forName: NativeWallpaperFiles.ready(for: id), object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.ready = true }
        }
    }

    func cancel() {
        if let token { center.removeObserver(token) }
        token = nil
    }

    func wait() async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(12)
        while clock.now < deadline {
            try Task.checkCancellation()
            if ready { return }
            try await clock.sleep(for: .milliseconds(25))
        }
        throw LockScreenError.rendererUnavailable
    }
}

@MainActor
private struct LegacyAerialStore {
    // Restore a wallpaper installed by Allpaper 0.2 after an interrupted quit or upgrade.
    private struct Recovery: Codable {
        let id: UUID
        let originalSelection: Data
        let originalCatalogue: Data
        let installedVersion: Int
    }

    private static let categoryID = "A80E1BB6-100C-418C-8E60-05A23901183F"
    private let files = FileManager.default
    private let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    private var state: URL { support.appendingPathComponent("com.gridness.allpaper", isDirectory: true) }
    private var journal: URL { state.appendingPathComponent("aerial-recovery.plist") }
    private var wallpaper: URL { support.appendingPathComponent("com.apple.wallpaper", isDirectory: true) }
    private var aerials: URL { wallpaper.appendingPathComponent("aerials", isDirectory: true) }
    private var manifest: URL { aerials.appendingPathComponent("manifest/entries.json") }
    private var index: URL { wallpaper.appendingPathComponent("Store/Index.plist") }
    private var videos: URL { aerials.appendingPathComponent("videos", isDirectory: true) }
    private var thumbnails: URL { aerials.appendingPathComponent("thumbnails", isDirectory: true) }

    func removeAbandonedStaging() throws {
        guard files.fileExists(atPath: state.path) else { return }
        for url in try files.contentsOfDirectory(at: state, includingPropertiesForKeys: nil) {
            let name = url.lastPathComponent
            if name.hasPrefix("staging-"), UUID(uuidString: String(name.dropFirst("staging-".count))) != nil {
                try files.removeItem(at: url)
            }
        }
    }

    func restore() throws {
        guard files.fileExists(atPath: journal.path) else { return }
        let recovery = try PropertyListDecoder().decode(Recovery.self, from: Data(contentsOf: journal))
        let id = recovery.id
        let original = try AerialSelection(data: recovery.originalSelection)
        let currentIndex = try Data(contentsOf: index)
        var selection = try AerialSelection(data: currentIndex)
        let changed = try selection.restore(id, from: original)
        if changed {
            try replace(index, original: currentIndex, replacement: selection.encoded())
        }
        // ASVS 15.4.2. Keep the recovery record and media if macOS selected the asset again.
        guard try !AerialSelection(data: Data(contentsOf: index)).selects(id) else { throw LockScreenError.changed }
        var catalogueChanged = false
        if files.fileExists(atPath: manifest.path) {
            let currentManifest = try Data(contentsOf: manifest)
            var catalogue = try Catalogue(data: currentManifest)
            if catalogue.assets.contains(where: { $0["id"] as? String == id.uuidString }) {
                catalogue.assets.removeAll { $0["id"] as? String == id.uuidString }
                catalogue.categories.removeAll {
                    $0["id"] as? String == Self.categoryID && $0["representativeAssetID"] as? String == id.uuidString
                }
                let remaining = try catalogue.encoded()
                let original = try Catalogue(data: recovery.originalCatalogue)
                let canRestoreOriginal: Bool
                if catalogue.version == recovery.installedVersion {
                    catalogue.version = original.version
                    canRestoreOriginal = try catalogue.encoded() == original.encoded()
                } else {
                    canRestoreOriginal = false
                }
                try replace(
                    manifest, original: currentManifest,
                    replacement: canRestoreOriginal ? recovery.originalCatalogue : remaining
                )
                catalogueChanged = true
            }
        }
        if changed || catalogueChanged { reloadWallpaper() }
        for url in [video(id), thumbnail(id)] where files.fileExists(atPath: url.path) {
            try files.removeItem(at: url)
        }
        try files.removeItem(at: journal)
    }

    private func video(_ id: UUID) -> URL { videos.appendingPathComponent("\(id.uuidString).mov") }
    private func thumbnail(_ id: UUID) -> URL { thumbnails.appendingPathComponent("\(id.uuidString).png") }

    private func replace(_ url: URL, original: Data, replacement: Data) throws {
        guard try Data(contentsOf: url) == original else { throw LockScreenError.changed }
        try replacement.write(to: url, options: .atomic)
    }

    private func reloadWallpaper() {
        // ASVS 1.2.5. Use fixed executable and argument names and the current user.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["-u", NSUserName(), "WallpaperAerialsExtension", "WallpaperAgent"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
    }
}

private struct Catalogue {
    private typealias Entry = [String: Any]
    private let root: Entry
    var version: Int
    var assets: [[String: Any]]
    var categories: [[String: Any]]

    init(data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Entry,
              let version = root["version"] as? Int, (0..<Int.max).contains(version),
              let assets = root["assets"] as? [Entry], let categories = root["categories"] as? [Entry] else {
            throw LockScreenError.invalidCatalogue
        }
        self.root = root
        self.version = version
        self.assets = assets
        self.categories = categories
    }

    func encoded() throws -> Data {
        var updated = root
        updated["version"] = version
        updated["assets"] = assets
        updated["categories"] = categories
        return try JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys])
    }
}
