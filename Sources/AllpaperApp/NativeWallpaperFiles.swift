// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Darwin
import Foundation

enum NativeWallpaperFiles {
    static let provider = "com.gridness.allpaper.wallpaper"
    static let displayPowerChanged = "\(provider).display-power-changed"
    static let formats = ["gif", "mp4", "mov"]
    static let support: URL = {
        // The wallpaper extension's Foundation home may be its sandbox container.
        let home = getpwuid(getuid()).map { URL(fileURLWithPath: String(cString: $0.pointee.pw_dir)) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/com.gridness.allpaper", isDirectory: true)
    }()
    static let mediaDirectory = support.appendingPathComponent("NativeWallpaper", isDirectory: true)

    static func directory(for id: UUID) -> URL {
        mediaDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func media(in directory: URL, format: String) -> URL {
        directory.appendingPathComponent("wallpaper").appendingPathExtension(format)
    }

#if ALLPAPER_POWER_BENCHMARK
    static let stillFixtureName = "allpaper-power-still"

    static func stillMarker(in directory: URL) -> URL {
        directory.appendingPathComponent(stillFixtureName)
    }
#endif

    static func ready(for id: UUID) -> Notification.Name {
        Notification.Name("\(provider).ready.\(id.uuidString)")
    }
}
