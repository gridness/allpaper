// SPDX-License-Identifier: MPL-2.0

import AllpaperControl
import AppKit
import Darwin
import Foundation

@main
struct AllpaperCLI {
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
        guard let name = arguments.first else {
            print(CLICommand.usage)
            return
        }
        guard let command = CLICommand(rawValue: name) else { throw CLIError.usage }

        switch command {
        case .help, .shortHelp, .longHelp:
            print(CLICommand.usage)
            return
        case .version:
            guard arguments.count == 1 else { throw CLIError.usage }
            let bundle = Bundle(url: try appURL())
            print(bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
            return
        case .start:
            guard arguments.count == 1 else { throw CLIError.usage }
            try await start()
            print("Allpaper is running.")
            return
        case .completions:
            // ASVS 2.2.1. Select a fixed shell script by name.
            guard arguments.count == 2, let shell = ShellCompletion(rawValue: arguments[1]) else {
                throw CLIError.message("Run allpaper completions <bash|zsh|fish>.")
            }
            print(shell.script)
            return
        case .skill:
            // ASVS 2.2.1. Read the fixed bundled skill file without user-supplied paths.
            guard arguments.count == 1 else { throw CLIError.usage }
            guard let bundle = Bundle(url: try appURL()),
                  let url = bundle.url(forResource: "SKILL", withExtension: "md", subdirectory: "skills/allpaper"),
                  let data = try? Data(contentsOf: url)
            else {
                throw CLIError.message("The bundled agent skill file is missing from Allpaper.app.")
            }
            try FileHandle.standardOutput.write(contentsOf: data)
            return
        default:
            break
        }

        let request = try request(for: command, arguments: arguments.dropFirst())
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

    private static func request(for command: CLICommand, arguments: ArraySlice<String>) throws -> Request {
        // ASVS 2.2.1. Only named lock-screen commands can reach the control socket.
        if command == .lockScreen, arguments.count == 1,
           let value = arguments.first, let mode = LockScreenMode(rawValue: value) {
            return Request(mode.action)
        }
        if command == .set, arguments.count == 1, let file = arguments.first {
            let path = (file as NSString).expandingTildeInPath
            return Request(.set, path: URL(fileURLWithPath: path).standardizedFileURL.path)
        }
        if arguments.isEmpty, let action = command.action {
            return Request(action)
        }
        throw CLIError.usage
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
    case usage
    case message(String)

    var errorDescription: String? {
        switch self {
        case .usage: "Unknown command or wrong number of arguments. Run allpaper --help."
        case let .message(text): text
        }
    }
}
