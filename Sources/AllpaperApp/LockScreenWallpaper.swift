// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
final class LockScreenWallpaper {
    private let store = AerialStore()
    private var preparation: Task<Void, Never>?
    private var stagedID: UUID?
    private var failure: String?
    private var active = false
    var statusDidChange: (() -> Void)?
    var isPreparingOrApplied: Bool { preparation != nil || active }

    static var supported: Bool {
        [26, 27].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    var status: String {
        if let failure { return failure }
        if preparation != nil { return "Preparing wallpaper." }
        return active ? "Wallpaper applied." : "Waiting for a playing wallpaper."
    }

    func recover() throws {
        guard Self.supported else { return }
        try store.restore()
        try store.removeAbandonedStaging()
    }

    func start(_ media: Media) {
        guard Self.supported else { return }
        let id = UUID()
        stagedID = id
        failure = nil
        let directory = store.stagingDirectory(for: id)
        let temporal = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27
        preparation = Task {
            defer {
                try? FileManager.default.removeItem(at: directory)
                if stagedID == id {
                    preparation = nil
                    stagedID = nil
                    statusDidChange?()
                }
            }
            do {
                try Task.checkCancellation()
                try store.prepare(directory)
                try await AerialMovie.prepare(media, in: directory, temporal: temporal)
                try Task.checkCancellation()
                try store.install(id: id, from: directory)
                active = true
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func stop() throws {
        preparation?.cancel()
        preparation = nil
        if let stagedID { try? FileManager.default.removeItem(at: store.stagingDirectory(for: stagedID)) }
        stagedID = nil
        failure = nil
        if Self.supported { try store.restore() }
        active = false
    }
}

@MainActor
private struct AerialStore {
    private struct Recovery: Codable {
        let id: UUID
        let originalSelection: Data
        let originalCatalogue: Data
        let installedVersion: Int
    }

    private static let categoryID = "A80E1BB6-100C-418C-8E60-05A23901183F"
    private static let subcategoryID = "4C2001ED-B801-423F-924C-190CC1CBDBF9"
    private static let bundledCatalogue = URL(fileURLWithPath:
        "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json"
    )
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

    // ASVS 5.3.2. Generated IDs identify files in fixed per-user directories.
    func stagingDirectory(for id: UUID) -> URL {
        state.appendingPathComponent("staging-\(id.uuidString)", isDirectory: true)
    }

    func prepare(_ directory: URL) throws {
        guard files.fileExists(atPath: manifest.path) else { throw LockScreenError.missingCatalogue }
        guard files.fileExists(atPath: index.path) else { throw LockScreenError.invalidSelection }
        try files.createDirectory(at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func removeAbandonedStaging() throws {
        guard files.fileExists(atPath: state.path) else { return }
        for url in try files.contentsOfDirectory(at: state, includingPropertiesForKeys: nil) {
            let name = url.lastPathComponent
            if name.hasPrefix("staging-"), UUID(uuidString: String(name.dropFirst("staging-".count))) != nil {
                try files.removeItem(at: url)
            }
        }
    }

    func install(id: UUID, from directory: URL) throws {
        try restore()
        let originalSelection = try Data(contentsOf: index)
        var selection = try AerialSelection(data: originalSelection)
        try selection.apply(id)
        let nextSelection = try selection.encoded()

        let originalManifest = try Data(contentsOf: manifest)
        var catalogue = try Catalogue(data: originalManifest)
        let bundled = try Catalogue(data: Data(contentsOf: Self.bundledCatalogue))
        // macOS favors its bundled catalogue when the downloaded version is equal.
        if catalogue.version <= bundled.version { catalogue.version = bundled.version + 1 }
        let movie = video(id)
        let preview = thumbnail(id)
        let shot = "allpaper-\(id.uuidString)"
        catalogue.assets.append([
            "id": id.uuidString,
            "shotID": shot,
            "accessibilityLabel": "Allpaper",
            "localizedNameKey": "Allpaper",
            "showInTopLevel": true,
            "includeInShuffle": false,
            "preferredOrder": 10000,
            "categories": [Self.categoryID],
            "subcategories": [Self.subcategoryID],
            "pointsOfInterest": ["0": "\(shot)_0"],
            "previewImage": preview.absoluteString,
            "url-4K-SDR-240FPS": movie.absoluteString,
        ])
        let group: [String: Any] = [
            "localizedNameKey": "Allpaper",
            "localizedDescriptionKey": "Allpaper",
            "preferredOrder": 10000,
            "previewImage": preview.absoluteString,
            "representativeAssetID": id.uuidString,
        ]
        var subcategory = group
        subcategory["id"] = Self.subcategoryID
        var category = group
        category["id"] = Self.categoryID
        category["subcategories"] = [subcategory]
        catalogue.categories.append(category)
        let nextManifest = try catalogue.encoded()

        try files.createDirectory(at: videos, withIntermediateDirectories: true)
        try files.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        let recovery = Recovery(
            id: id, originalSelection: originalSelection,
            originalCatalogue: originalManifest, installedVersion: catalogue.version
        )
        try PropertyListEncoder().encode(recovery).write(to: journal, options: .atomic)
        do {
            try files.moveItem(at: directory.appendingPathComponent("wallpaper.mov"), to: movie)
            try files.moveItem(at: directory.appendingPathComponent("wallpaper.png"), to: preview)
            try replace(manifest, original: originalManifest, replacement: nextManifest)
            try replace(index, original: originalSelection, replacement: nextSelection)
        } catch {
            try restore()
            throw error
        }
        reloadWallpaper()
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
