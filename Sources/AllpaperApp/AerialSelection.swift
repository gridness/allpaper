// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Foundation

enum LockScreenError: LocalizedError {
    case unsupported, invalidCatalogue, invalidSelection, changed, rendererUnavailable

    var errorDescription: String? {
        switch self {
        case .unsupported: "Animated lock-screen wallpaper requires macOS 26 or 27."
        case .invalidCatalogue: "Allpaper could not read the macOS Aerial catalogue."
        case .invalidSelection: "Allpaper could not read the macOS wallpaper selection."
        case .changed: "System wallpaper settings changed during the update. Try again."
        case .rendererUnavailable: "The native wallpaper renderer did not start. Allpaper restored your previous wallpaper."
        }
    }
}

// WallpaperAgent owns this per-user format. Preserve the idle (screen saver) choice
// and restore only wallpaper choices still pointing to Allpaper's asset.
struct AerialSelection {
    typealias Plist = [String: Any]
    static let aerialProvider = "com.apple.wallpaper.choice.aerials"
    private var root: Plist

    init(data: Data) throws {
        guard let root = try Self.decode(data), !Self.addresses(in: root).isEmpty else {
            throw LockScreenError.invalidSelection
        }
        self.root = root
    }

    mutating func apply(_ id: UUID, provider: String) throws {
        let now = Date()
        let configuration = provider == Self.aerialProvider
            ? try Self.encode(["assetID": id.uuidString]) : Data(id.uuidString.utf8)
        let surface: Plist = [
            "Content": [
                "Choices": [[
                    "Provider": provider,
                    "Configuration": configuration,
                    "Files": [],
                ]],
                "EncodedOptionValues": try Self.encode(["values": [:] as Plist]),
                "Shuffle": "$null",
            ] as Plist,
            "LastSet": now,
            "LastUse": now,
        ]
        for address in Self.addresses(in: root) {
            guard var state = Self.value(in: root, at: address) as? Plist,
                  let key = Self.surfaceKey(in: state), state[key] is Plist else {
                throw LockScreenError.invalidSelection
            }
            state[key] = surface
            Self.set(state, in: &root, at: address[...])
        }
    }

    mutating func restore(_ id: UUID, from original: Self, provider: String = aerialProvider) throws -> Bool {
        var restored = false
        for address in Self.addresses(in: root) {
            guard var state = Self.value(in: root, at: address) as? Plist,
                  let key = Self.surfaceKey(in: state),
                  Self.assetID(in: state[key], provider: provider) == id else { continue }
            // A display or Space can be created while Allpaper is active. Use the
            // previous system default when it had no previous selection of its own.
            guard let previous = original.previousSurface(at: address) else {
                throw LockScreenError.invalidSelection
            }
            state[key] = previous
            Self.set(state, in: &root, at: address[...])
            restored = true
        }
        return restored
    }

    func selects(_ id: UUID, provider: String = aerialProvider) -> Bool {
        Self.addresses(in: root).contains { address in
            guard let state = Self.value(in: root, at: address) as? Plist,
                  let key = Self.surfaceKey(in: state) else { return false }
            return Self.assetID(in: state[key], provider: provider) == id
        }
    }

    func encoded() throws -> Data { try Self.encode(root) }

    private func previousSurface(at address: [String]) -> Plist? {
        for candidate in [address, ["AllSpacesAndDisplays"], ["SystemDefault"]] {
            if let state = Self.value(in: root, at: candidate) as? Plist,
               let key = Self.surfaceKey(in: state), let surface = state[key] as? Plist {
                return surface
            }
        }
        return nil
    }

    private static func surfaceKey(in state: Plist) -> String? {
        switch state["Type"] as? String {
        case "individual": "Desktop"
        case "linked": "Linked"
        default: nil
        }
    }

    private static func assetID(in surface: Any?, provider: String) -> UUID? {
        guard let content = (surface as? Plist)?["Content"] as? Plist,
              let choice = (content["Choices"] as? [Plist])?.first,
              choice["Provider"] as? String == provider,
              let data = choice["Configuration"] as? Data else { return nil }
        let id = provider == aerialProvider
            ? (try? decode(data))?["assetID"] as? String : String(data: data, encoding: .utf8)
        return id.flatMap(UUID.init(uuidString:))
    }

    private static func addresses(in root: Plist) -> [[String]] {
        var addresses = ["AllSpacesAndDisplays", "SystemDefault"].filter { root[$0] != nil }.map { [$0] }
        if let displays = root["Displays"] as? Plist {
            addresses += displays.keys.map { ["Displays", $0] }
        }
        if let spaces = root["Spaces"] as? [String: Plist] {
            for (id, space) in spaces {
                if space["Default"] != nil { addresses.append(["Spaces", id, "Default"]) }
                if let displays = space["Displays"] as? Plist {
                    addresses += displays.keys.map { ["Spaces", id, "Displays", $0] }
                }
            }
        }
        return addresses
    }

    private static func value(in root: Plist, at address: [String]) -> Any? {
        address.reduce(root as Any?) { ($0 as? Plist)?[$1] }
    }

    private static func set(_ value: Plist, in root: inout Plist, at address: ArraySlice<String>) {
        guard let key = address.first else { return }
        if address.count == 1 {
            root[key] = value
        } else if var child = root[key] as? Plist {
            set(value, in: &child, at: address.dropFirst())
            root[key] = child
        }
    }

    private static func decode(_ data: Data) throws -> Plist? {
        try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? Plist
    }

    private static func encode(_ value: Plist) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }
}
