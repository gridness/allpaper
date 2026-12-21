// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import AllpaperControl
import Foundation

enum CLICommand: String, CaseIterable {
    case start, set, lockScreen = "lock-screen", pause, resume, clear, status, quit
    case completions, skill, skillFlag = "--skill", version = "--version", help, shortHelp = "-h", longHelp = "--help"

    var summary: String {
        switch self {
        case .start: "Launch the menu bar app"
        case .set: "Set a local GIF, MP4, or MOV wallpaper and launch if needed"
        case .lockScreen: "Animate the macOS 26 or 27 lock screen"
        case .pause: "Pause the current wallpaper"
        case .resume: "Resume the current wallpaper"
        case .clear: "Show the system wallpaper"
        case .status: "Show the app and playback status"
        case .quit: "Quit the menu bar app"
        case .completions: "Generate shell completions"
        case .skill: "Install, uninstall, or print the agent skill"
        case .skillFlag: "Print the agent skill file"
        case .version: "Show the Allpaper version"
        case .help, .shortHelp, .longHelp: "Show command help"
        }
    }

    var action: Action? {
        switch self {
        case .pause: .pause
        case .resume: .resume
        case .clear: .clear
        case .status: .status
        case .quit: .quit
        default: nil
        }
    }

    static var usage: String {
        let lines = allCases.filter { $0 != .shortHelp && $0 != .longHelp }.map { command in
            let title: String
            switch command {
            case .set: title = "\(command.rawValue) <file>"
            case .lockScreen: title = "\(command.rawValue) \(LockScreenMode.allCases.map(\.rawValue).joined(separator: "|"))"
            case .completions: title = "\(command.rawValue) <bash|zsh|fish>"
            case .skill: title = "\(command.rawValue) \(SkillAction.allCases.map(\.rawValue).joined(separator: "|"))"
            case .help: title = "help, -h, --help"
            default: title = command.rawValue
            }
            return "  \(title.padding(toLength: 32, withPad: " ", startingAt: 0))\(command.summary)"
        }
        return "Usage: allpaper <command>\n\n" + lines.joined(separator: "\n")
    }
}

enum LockScreenMode: String, CaseIterable {
    case on, off, status

    var action: Action {
        switch self {
        case .on: .lockScreenOn
        case .off: .lockScreenOff
        case .status: .lockScreenStatus
        }
    }
}
