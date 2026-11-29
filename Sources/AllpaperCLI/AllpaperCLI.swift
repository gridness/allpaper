// SPDX-License-Identifier: MPL-2.0

import AllpaperControl
import AppKit
import Darwin
import Foundation

@main
struct AllpaperCLI {
    private static let help = """
        Usage: allpaper <command>

          start                       Launch the menu bar app
          set <file>                  Set a local GIF, MP4, or MOV wallpaper and launch if needed
          lock-screen on|off|status   Animate the macOS 26 or 27 lock screen
          pause                       Pause the current wallpaper
          resume                      Resume the current wallpaper
          clear                       Show the system wallpaper
          status                      Show the app and playback status
          quit                        Quit the menu bar app
          --version                   Show the Allpaper version
        """

    @MainActor
    static func main() async {
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("allpaper: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    private static func run(_ arguments: [String]) async throws {
        guard let command = arguments.first, !["-h", "--help", "help"].contains(command) else {
            print(help)
            return
        }

        if command == "--version", arguments.count == 1 {
            let bundle = Bundle(url: try appURL())
            print(bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
            return
        }

        if command == "start", arguments.count == 1 {
            try await start()
            print("Allpaper is running.")
            return
        }

        let request = try request(for: arguments)
        let reply: Reply
        do {
            reply = try ControlClient.send(request)
        } catch ControlError.notRunning {
            if [.status, .quit, .lockScreenStatus].contains(request.action) {
                print("Allpaper is stopped.")
                return
            }
            guard request.action.startsApp else { throw ControlError.notRunning }
            try await start()
            reply = try ControlClient.send(request)
        }
        if !reply.success { throw CLIError.message(reply.message) }
        print(reply.message)
    }

    private static func request(for arguments: [String]) throws -> Request {
        // ASVS 2.2.1. Only named lock-screen commands can reach the control socket.
        switch arguments {
        case ["lock-screen", "on"]: return Request(.lockScreenOn)
        case ["lock-screen", "off"]: return Request(.lockScreenOff)
        case ["lock-screen", "status"]: return Request(.lockScreenStatus)
        default: break
        }
        if arguments.count == 2, arguments[0] == "set" {
            let path = (arguments[1] as NSString).expandingTildeInPath
            return Request(.set, path: URL(fileURLWithPath: path).standardizedFileURL.path)
        }
        if arguments.count == 1, let action = Action(rawValue: arguments[0]),
           [.pause, .resume, .clear, .status, .quit].contains(action) {
            return Request(action)
        }
        throw CLIError.message("Unknown command or wrong number of arguments. Run allpaper --help.")
    }

    @MainActor
    private static func start() async throws {
        do {
            _ = try ControlClient.send(Request(.status))
            return
        } catch ControlError.notRunning {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            _ = try await NSWorkspace.shared.openApplication(at: appURL(), configuration: configuration)
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while clock.now < deadline {
            do {
                _ = try ControlClient.send(Request(.status))
                return
            } catch ControlError.notRunning {
                try await clock.sleep(for: .milliseconds(100))
            }
        }
        throw CLIError.message("Allpaper started without opening its control socket.")
    }

    private static func appURL() throws -> URL {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [UInt8](repeating: 0, count: Int(size))
        let status = buffer.withUnsafeMutableBytes {
            _NSGetExecutablePath($0.bindMemory(to: CChar.self).baseAddress, &size)
        }
        guard status == 0 else { throw CLIError.message("Could not locate the Allpaper executable.") }

        let executable = URL(fileURLWithPath: String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self))
            .resolvingSymlinksInPath()
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard Bundle(url: bundle)?.bundleIdentifier == "com.gridness.allpaper" else {
            throw CLIError.message("The CLI must be installed with Allpaper.app. Use Homebrew or build the app bundle.")
        }
        return bundle
    }
}

private enum CLIError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self { case let .message(text): text }
    }
}
