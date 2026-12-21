// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

private let interval = 15 * 60
private let stillName = "allpaper-power-still"
private let formatVersion = 5
private let clock = ContinuousClock()

private func progress(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

private struct BenchmarkError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func sha256(of file: URL) throws -> String {
    let input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    var hash = SHA256()
    while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

private enum Mode: String, Codable, CaseIterable {
    case desktop, lock
}

private struct Display: Codable, Equatable {
    let id: CGDirectDisplayID
    let awake: Bool
    let brightness: Float?
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let mirrors: CGDirectDisplayID
}

private struct BatteryCounters {
    let updatedAt: UInt64
    let samples: UInt64
    let sumMilliwatts: UInt64
}

private struct BatteryInterval: Codable {
    let seconds: UInt64
    let samples: UInt64
    let sumMilliwatts: UInt64

    var averageMilliwatts: Decimal { Decimal(sumMilliwatts) / Decimal(samples) }
}

private func windowAverageMilliwatts(_ intervals: [BatteryInterval], over seconds: Int) -> Decimal? {
    guard seconds > 0 else { return nil }
    var remaining = UInt64(seconds)
    var total = Decimal.zero
    for interval in intervals {
        guard interval.seconds > 0, interval.samples > 0, interval.sumMilliwatts > 0 else { return nil }
        let used = min(remaining, interval.seconds)
        total += interval.averageMilliwatts * Decimal(used)
        remaining -= used
        if remaining == 0 { return total / Decimal(seconds) }
    }
    return nil
}

private struct Measurement: Codable {
    let watts: Double
    let batterySamples: UInt64
    let publishedSeconds: UInt64
    let firstPublication: UInt64
    let lastPublication: UInt64
    let intervals: [BatteryInterval]

    func averageMilliwatts(over seconds: Int) -> Decimal? {
        guard lastPublication >= firstPublication,
              lastPublication - firstPublication == publishedSeconds else { return nil }
        var remainingSeconds = publishedSeconds
        var remainingSamples = batterySamples
        for interval in intervals {
            guard interval.seconds <= remainingSeconds, interval.samples <= remainingSamples else { return nil }
            remainingSeconds -= interval.seconds
            remainingSamples -= interval.samples
        }
        guard remainingSeconds == 0, remainingSamples == 0 else { return nil }
        return windowAverageMilliwatts(intervals, over: seconds)
    }
}

private func holdDisplayAwake() throws -> IOPMAssertionID {
    var assertion: IOPMAssertionID = 0
    let result = IOPMAssertionCreateWithName(
        "PreventUserIdleDisplaySleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Allpaper power benchmark" as CFString, &assertion
    )
    guard result == kIOReturnSuccess else { throw BenchmarkError("Could not keep the display awake during the pair.") }
    return assertion
}

private final class Sensors {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias GetAmbientLightCompensation = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
    private let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    private let hid = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    private let displayServices = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY
    )
    private lazy var getBrightness = displayServices.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetBrightness.self) }
    private lazy var getAmbientLightCompensation = displayServices
        .flatMap { dlsym($0, "DisplayServicesAmbientLightCompensationEnabled") }
        .map { unsafeBitCast($0, to: GetAmbientLightCompensation.self) }

    deinit {
        if battery != IO_OBJECT_NULL { IOObjectRelease(battery) }
        if hid != IO_OBJECT_NULL { IOObjectRelease(hid) }
        if let displayServices { dlclose(displayServices) }
    }

    func batteryCounters() throws -> BatteryCounters {
        var properties: Unmanaged<CFMutableDictionary>?
        guard battery != IO_OBJECT_NULL,
              IORegistryEntryCreateCFProperties(battery, &properties, nil, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any],
              let connected = values["ExternalConnected"] as? Bool,
              let charging = values["IsCharging"] as? Bool,
              let updatedAt = values["UpdateTime"] as? NSNumber, updatedAt.uint64Value > 0,
              let data = values["PowerTelemetryData"] as? [String: Any],
              let samples = data["SystemLoadAccumulatorCount"] as? NSNumber,
              let total = data["AccumulatedSystemLoad"] as? NSNumber else {
            throw BenchmarkError("Could not read the whole-Mac power counters.")
        }
        guard !connected, !charging else {
            throw BenchmarkError("The Mac must run on its battery throughout the measurement.")
        }
        return BatteryCounters(updatedAt: updatedAt.uint64Value, samples: samples.uint64Value,
                               sumMilliwatts: total.uint64Value)
    }

    func sessionMode() throws -> Mode {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            throw BenchmarkError("Could not read the graphical session.")
        }
        return session["CGSSessionScreenIsLocked"] as? Bool == true ? .lock : .desktop
    }

    func displays(for mode: Mode) throws -> [Display] {
        var count: UInt32 = 0
        guard try sessionMode() == mode,
              CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            throw BenchmarkError("Expected the \(mode.rawValue) screen with a display on.")
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else {
            throw BenchmarkError("Could not read the display configuration.")
        }
        let displays = ids.prefix(Int(count)).sorted().map { id in
            var reading: Float = 0
            let brightness = getBrightness?(id, &reading) == 0 && reading.isFinite ? reading : nil
            let displayMode = CGDisplayCopyDisplayMode(id)
            return Display(id: id, awake: CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0,
                           brightness: brightness, pixelWidth: displayMode?.pixelWidth ?? 0,
                           pixelHeight: displayMode?.pixelHeight ?? 0, refreshRate: displayMode?.refreshRate ?? 0,
                           mirrors: CGDisplayMirrorsDisplay(id))
        }
        guard displays.contains(where: \.awake) else {
            throw BenchmarkError("Expected the \(mode.rawValue) screen with a display on.")
        }
        guard !displays.contains(where: { $0.awake && $0.brightness == nil }) else {
            throw BenchmarkError("Could not read the brightness of all awake displays.")
        }
        return displays
    }

    func lastInput() -> ContinuousClock.Instant? {
        guard hid != IO_OBJECT_NULL,
              let nanos = IORegistryEntryCreateCFProperty(hid, "HIDIdleTime" as CFString, nil, 0)?
                .takeRetainedValue() as? NSNumber else { return nil }
        return clock.now - .nanoseconds(nanos.int64Value)
    }

    func preflight(for mode: Mode, fixedBrightness: Bool) throws -> [Display] {
        _ = try batteryCounters()
        let displays = try displays(for: mode)
        if fixedBrightness {
            for display in displays where display.awake {
                var enabled = false
                if getAmbientLightCompensation?(display.id, &enabled) == 0, enabled {
                    throw BenchmarkError("Automatic brightness is enabled on display \(display.id). Turn it off in Displays settings for the pair.")
                }
            }
        }
        return displays
    }
}

private func waitForLock(until deadline: ContinuousClock.Instant, sessionMode: () throws -> Mode) async throws {
    try Task.checkCancellation()
    guard try sessionMode() != .lock else { return }
    progress("Lock this Mac to begin the lock-screen measurement.")
    while true {
        guard clock.now < deadline else {
            throw BenchmarkError("The screen was not locked before the wait expired.")
        }
        try await clock.sleep(until: min(deadline, clock.now + .milliseconds(250)))
        if try sessionMode() == .lock { return }
    }
}

private func measure(
    _ sensors: Sensors, mode: Mode, displays: [Display], renderer: Renderer, seconds: Int, pilot: Bool
) async throws -> Measurement {
    let lastInput = sensors.lastInput()
    if !pilot && lastInput == nil { throw BenchmarkError("Could not read input activity.") }

    func checkConditions() throws {
        guard kill(renderer.pid, 0) == 0, FileManager.default.fileExists(atPath: renderer.media.path) else {
            throw BenchmarkError("Wallpaper renderer or selection changed during the measurement.")
        }
        let currentDisplays = try sensors.displays(for: mode)
        if currentDisplays != displays {
            for (before, after) in zip(displays, currentDisplays) where before.id == after.id {
                if let original = before.brightness, let changed = after.brightness, original != changed {
                    throw BenchmarkError("Brightness on display \(before.id) changed from \(original) to \(changed).")
                }
            }
            throw BenchmarkError("Display configuration changed during the measurement.")
        }
        if !pilot {
            guard let lastInput, let current = sensors.lastInput(), current <= lastInput + .milliseconds(500) else {
                throw BenchmarkError("Input activity interrupted the measurement.")
            }
        }
    }

    return try await measurePower(sensors, seconds: seconds, checkConditions: checkConditions)
}

private func measurePower(
    _ sensors: Sensors, seconds: Int, checkConditions: () throws -> Void
) async throws -> Measurement {
    // The registry keeps readings cached between battery polls. Begin at a new
    // publication. Use its timestamp for the measurement window.
    try checkConditions()
    let previous = try sensors.batteryCounters()
    let refreshDeadline = clock.now + .seconds(75)
    var initial = previous
    while initial.updatedAt <= previous.updatedAt || initial.samples <= previous.samples {
        guard clock.now < refreshDeadline else {
            throw BenchmarkError("The battery power counters did not refresh.")
        }
        try await clock.sleep(for: .seconds(2))
        try checkConditions()
        initial = try sensors.batteryCounters()
    }
    let started = clock.now
    let target = UInt64(seconds)
    let deadline = started + .seconds(seconds + 75)
    var last = initial
    var intervals: [BatteryInterval] = []
    var next = started + .seconds(5)
    while next <= deadline {
        try await clock.sleep(until: next, tolerance: .milliseconds(100))
        try checkConditions()
        let final = try sensors.batteryCounters()
        guard final.updatedAt >= last.updatedAt, final.samples >= last.samples,
              final.sumMilliwatts >= last.sumMilliwatts else {
            throw BenchmarkError("The battery power counters or their timestamps moved backward.")
        }
        if final.updatedAt > last.updatedAt, final.samples > last.samples {
            intervals.append(BatteryInterval(seconds: final.updatedAt - last.updatedAt,
                                             samples: final.samples - last.samples,
                                             sumMilliwatts: final.sumMilliwatts - last.sumMilliwatts))
            last = final
        }
        let elapsed = started.duration(to: clock.now)
        let published = last.updatedAt - initial.updatedAt
        if published >= target && elapsed >= .seconds(seconds) {
            guard let average = windowAverageMilliwatts(intervals, over: seconds) else {
                throw BenchmarkError("The battery power counter did not provide a complete interval.")
            }
            // If the last batch straddles the endpoint, use only its overlap
            // with the requested window. Both phases stay fixed until it arrives.
            return Measurement(watts: NSDecimalNumber(decimal: average / 1000).doubleValue,
                               batterySamples: last.samples - initial.samples,
                               publishedSeconds: published, firstPublication: initial.updatedAt,
                               lastPublication: last.updatedAt, intervals: intervals)
        }
        next += .seconds(5)
    }
    throw BenchmarkError("The battery published \(last.updatedAt - initial.updatedAt) of \(seconds) required seconds.")
}

private struct Renderer {
    let pid: pid_t
    let media: URL
}

private func processID(_ executable: URL) -> pid_t? {
    let estimatedCount = Int(proc_listallpids(nil, 0))
    guard estimatedCount > 0 else { return nil }
    var pids = [pid_t](repeating: 0, count: estimatedCount + 128)
    let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard count > 0 else { return nil }
    // Darwin's PROC_PIDPATHINFO_MAXSIZE is defined as 4 * MAXPATHLEN.
    var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    for pid in pids.prefix(Int(count)) where pid > 0 {
        let length = bytes.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        if length > 0, String(bytes: bytes.prefix(Int(length)).prefix(while: { $0 != 0 }),
                              encoding: .utf8) == executable.path {
            return pid
        }
    }
    return nil
}

private struct TestedBuild: Codable, Equatable {
    let applicationSHA256: String
    let rendererSHA256: String
}

private struct Wallpaper: Sendable {
    private let executable: URL
    private let cli: URL
    private let renderer: URL
    private let staged = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.gridness.allpaper/NativeWallpaper")

    init(bundle: URL) throws {
        executable = bundle.appendingPathComponent("Contents/MacOS/AllpaperApp")
        cli = bundle.appendingPathComponent("Contents/MacOS/allpaper")
        renderer = bundle.appendingPathComponent(
            "Contents/Extensions/AllpaperWallpaperExtension.appex/Contents/MacOS/AllpaperWallpaperExtension"
        )
        guard processID(executable) != nil else {
            throw BenchmarkError("Start the specified power benchmark build first.")
        }
    }

    func testedBuild() throws -> TestedBuild {
        try TestedBuild(applicationSHA256: sha256(of: executable), rendererSHA256: sha256(of: renderer))
    }

    func selectedMovie() -> URL? {
        let domain = "com.gridness.allpaper" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let path = CFPreferencesCopyAppValue("wallpaperPath" as CFString, domain) as? String else {
            return nil
        }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath()
    }

    func select(_ movie: URL) throws { _ = try command(["set", movie.path]) }

    func isRunning(_ instance: Renderer) -> Bool {
        processID(renderer) == instance.pid && FileManager.default.fileExists(atPath: instance.media.path)
    }

    func ready(still: Bool) async throws -> Renderer {
        let deadline = clock.now + .seconds(20)
        while clock.now < deadline {
            let selected = try command(["lock-screen", "status"]).contains("Wallpaper applied.")
            let directories = (try? FileManager.default.contentsOfDirectory(at: staged, includingPropertiesForKeys: nil))
                ?? []
            if selected, directories.count == 1, let stage = directories.first,
               FileManager.default.fileExists(atPath: stage.appendingPathComponent(stillName).path) == still,
               let pid = processID(renderer), let movie = selectedMovie() {
                let media = stage.appendingPathComponent("wallpaper").appendingPathExtension(movie.pathExtension.lowercased())
                if FileManager.default.fileExists(atPath: media.path) { return Renderer(pid: pid, media: media) }
            }
            try await clock.sleep(for: .milliseconds(250))
        }
        throw BenchmarkError("The expected wallpaper renderer and fixture did not become ready.")
    }

    private func command(_ arguments: [String]) throws -> String {
        // ASVS 1.2.5. Pass paths directly to the Allpaper CLI, outside the measurement window.
        let process = Process()
        let output = Pipe()
        process.executableURL = cli
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let reply = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard process.terminationStatus == 0 else { throw BenchmarkError(reply) }
        return reply
    }
}

private struct Record: Codable {
    let version: Int
    let mode: Mode
    let pair: Int?
    let pilot: Bool
    let movieSHA256: String
    let testedBuild: TestedBuild
    let seconds: Int
    let displays: [Display]
    let started: Double
    var motion: Measurement?
    var still: Measurement?
    var differenceWatts: Double?
}

private func capture(bundle: URL, mode: Mode, pair: Int?, output: URL, pilot: Bool) async throws {
    let files = FileManager.default
    let partial = output.appendingPathExtension("partial")
    guard !files.fileExists(atPath: output.path), !files.fileExists(atPath: partial.path) else {
        throw BenchmarkError("Choose a new output file and keep any existing partial record.")
    }
    let sensors = Sensors()
    let startingMode = mode == .lock ? try sensors.sessionMode() : mode
    _ = try sensors.preflight(for: startingMode, fixedBrightness: !pilot)
    let wallpaper = try Wallpaper(bundle: bundle)
    let testedBuild = try wallpaper.testedBuild()
    guard let movie = wallpaper.selectedMovie(), movie.deletingPathExtension().lastPathComponent != stillName,
          ["mp4", "mov"].contains(movie.pathExtension.lowercased()) else {
        throw BenchmarkError("Select the original MP4 or MOV in Allpaper before starting.")
    }
    let assertion = try pilot && mode == .desktop ? nil : holdDisplayAwake()
    defer { if let assertion { IOPMAssertionRelease(assertion) } }
    _ = try await wallpaper.ready(still: false)
    if mode == .lock {
        try await waitForLock(until: clock.now + .seconds(120), sessionMode: sensors.sessionMode)
    }
    let displays = try sensors.preflight(for: mode, fixedBrightness: !pilot)

    // ASVS 5.3.2. Keep the exact copy in a private directory under a fixed fixture name.
    let scratch = files.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("allpaper-power-\(UUID())")
    try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var canRemoveFixture = true
    defer { if canRemoveFixture { try? files.removeItem(at: scratch) } }
    let fixture = scratch.appendingPathComponent(stillName).appendingPathExtension(movie.pathExtension)
        .resolvingSymlinksInPath()
    try files.copyItem(at: movie, to: fixture)
    let digest = try sha256(of: fixture)
    let seconds = pilot ? 120 : interval
    var record = Record(version: formatVersion, mode: mode, pair: pair, pilot: pilot,
                        movieSHA256: digest, testedBuild: testedBuild, seconds: seconds,
                        displays: displays, started: Date().timeIntervalSince1970)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(record).write(to: partial, options: .withoutOverwriting)
    var hasCheckpoint = false
    defer { if !hasCheckpoint { try? files.removeItem(at: partial) } }
    let phases = pair.map { $0 % 2 == 0 ? [true, false] : [false, true] } ?? [true]
    var expected = movie
    var failure: Error?
    do {
        for still in phases {
            try Task.checkCancellation()
            guard wallpaper.selectedMovie() == expected else {
                throw BenchmarkError("Wallpaper selection changed during the measurement.")
            }
            let selection = still ? fixture : movie
            if selection != expected { try wallpaper.select(selection) }
            expected = selection
            let renderer = try await wallpaper.ready(still: still)
            guard try sha256(of: renderer.media) == digest else {
                throw BenchmarkError("The staged wallpaper does not match the movie selected for this pair.")
            }
            let phase = still ? "still" : "motion"
            progress("Measuring \(mode.rawValue) with \(phase) wallpaper.")
            try await clock.sleep(for: .seconds(65))
            let value = try await measure(sensors, mode: mode, displays: displays, renderer: renderer,
                                          seconds: seconds, pilot: pilot)
            guard wallpaper.isRunning(renderer), wallpaper.selectedMovie() == expected else {
                throw BenchmarkError("Wallpaper renderer or selection changed during the measurement.")
            }
            guard try wallpaper.testedBuild() == testedBuild else {
                throw BenchmarkError("The app or renderer build changed during the measurement.")
            }
            if still { record.still = value } else { record.motion = value }
            if let motion = record.motion, let still = record.still {
                record.differenceWatts = motion.watts - still.watts
            }
            try encoder.encode(record).write(to: partial, options: .atomic)
            hasCheckpoint = true
            progress(String(format: "%@: %.3f W (%llu readings published over %llu s)",
                            phase, value.watts, value.batterySamples, value.publishedSeconds))
        }
    } catch {
        failure = error
    }
    do {
        if wallpaper.selectedMovie() == fixture {
            try wallpaper.select(movie)
            _ = try await Task.detached { try await wallpaper.ready(still: false) }.value
        }
    } catch {
        canRemoveFixture = false
        let original = failure.map { "\($0.localizedDescription) " } ?? ""
        throw BenchmarkError("\(original)Could not restore the movie. Fixture kept at \(fixture.path). \(error.localizedDescription)")
    }
    if let failure { throw failure }
    try encoder.encode(record).write(to: output, options: .withoutOverwriting)
    hasCheckpoint = false
}

private func runCapture(bundle: URL, mode: Mode, pair: Int?, output: URL, pilot: Bool) async throws {
    let operation = Task { try await capture(bundle: bundle, mode: mode, pair: pair, output: output, pilot: pilot) }
    let signals = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { operation.cancel() }
        source.activate()
        return source
    }
    defer { signals.forEach { $0.cancel() } }
    try await operation.value
}

private func report(_ paths: [String]) throws {
    let decoder = JSONDecoder()
    let records = try paths.map { path in
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let record = try? decoder.decode(Record.self, from: data) else {
            throw BenchmarkError("Invalid or unsupported power benchmark record: \(path)")
        }
        return record
    }
    guard records.count == 6,
          records.allSatisfy({ $0.version == formatVersion && !$0.pilot && $0.seconds == interval }),
          Set(records.map(\.movieSHA256)).count == 1 else {
        throw BenchmarkError("Provide six full pairs from this version of the benchmark, all for the same movie.")
    }
    guard let testedBuild = records.first?.testedBuild,
          records.allSatisfy({ $0.testedBuild == testedBuild }) else {
        throw BenchmarkError("The six pairs must use the same Allpaper app and renderer build.")
    }
    var summaries: [String] = []
    for mode in Mode.allCases {
        let pairs = records.filter { $0.mode == mode }
        guard pairs.count == 3, pairs.compactMap(\.pair).sorted() == [1, 2, 3] else {
            throw BenchmarkError("Expected three distinct \(mode.rawValue) pairs.")
        }
        let differences = try pairs.map { pair in
            guard let motion = pair.motion, let still = pair.still,
                  motion.lastPublication <= still.firstPublication || still.lastPublication <= motion.firstPublication,
                  let motionPower = motion.averageMilliwatts(over: interval),
                  let stillPower = still.averageMilliwatts(over: interval) else {
                throw BenchmarkError("Each pair needs two full readings from the battery counters.")
            }
            return motionPower - stillPower
        }
        let median = differences.sorted()[1]
        let result = median <= 200 ? "within limit" : "exceeds limit"
        let watts = NSDecimalNumber(decimal: median / 1000).doubleValue
        summaries.append(String(format: "%@: median difference %+.3f W (%@ of +0.200 W)", mode.rawValue, watts, result))
    }
    for summary in summaries { print(summary) }
}

@main
private enum PowerBenchmark {
    static func main() async {
        var arguments = Array(CommandLine.arguments.dropFirst())
        let usage = """
        Usage:
          power-benchmark check desktop|lock
          power-benchmark pair APP desktop|lock 1|2|3 OUTPUT [--pilot]
          power-benchmark baseline APP desktop|lock OUTPUT [--pilot]
          power-benchmark report FILES...
        """
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return
        }
        do {
            if arguments.count == 2, arguments[0] == "check", let mode = Mode(rawValue: arguments[1]) {
                _ = try Sensors().preflight(for: mode, fixedBrightness: true)
                print("Battery and display preflight passed for \(mode.rawValue).")
                return
            }
            if arguments.first == "report" {
                try report(Array(arguments.dropFirst()))
                return
            }
            let pilot = arguments.last == "--pilot"
            if pilot { arguments.removeLast() }
            if arguments.count >= 4, let mode = Mode(rawValue: arguments[2]) {
                let bundle = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
                if arguments[0] == "pair", arguments.count == 5, let pair = Int(arguments[3]), (1...3).contains(pair) {
                    try await runCapture(bundle: bundle, mode: mode, pair: pair,
                                         output: URL(fileURLWithPath: arguments[4]), pilot: pilot)
                    return
                }
                if arguments[0] == "baseline", arguments.count == 4 {
                    try await runCapture(bundle: bundle, mode: mode, pair: nil,
                                         output: URL(fileURLWithPath: arguments[3]), pilot: pilot)
                    return
                }
            }
            throw BenchmarkError(usage)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
