// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Darwin
import Foundation

#if !arch(arm64)
#error("Allpaper requires Apple Silicon.")
#endif

public enum Action: String, Codable, Sendable, CaseIterable {
    case set, pause, resume, clear, status, quit
    case lockScreenOn = "lock-screen-on"
    case lockScreenOff = "lock-screen-off"
    case lockScreenStatus = "lock-screen-status"

    public var startsApp: Bool {
        self == .set || self == .lockScreenOn || self == .lockScreenOff
    }
}

public struct Request: Codable, Sendable {
    public let action: Action
    public let path: String?

    public init(_ action: Action, path: String? = nil) {
        self.action = action
        self.path = path
    }
}

public struct Reply: Codable, Sendable {
    public let message: String
    public let success: Bool

    public init(_ message: String, success: Bool = true) {
        self.message = message
        self.success = success
    }
}

public enum ControlError: LocalizedError, Equatable {
    case notRunning
    case serverAlreadyRunning
    case invalidEndpoint
    case invalidPeer
    case messageTooLarge
    case io(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .notRunning: "Allpaper is stopped."
        case .serverAlreadyRunning: "Allpaper is already running."
        case .invalidEndpoint: "The Allpaper control socket location is invalid."
        case .invalidPeer: "The Allpaper control connection belongs to another user."
        case .messageTooLarge: "The Allpaper control message is too large."
        case let .io(operation, code): "\(operation) failed: \(String(cString: strerror(code)))"
        }
    }
}

public enum ControlClient {
    public static func send(_ request: Request) throws -> Reply {
        let path = try ControlEndpoint().socket
        let socket = try Socket()
        if try withAddress(path, { connect(socket.fd, $0, $1) }) != 0 {
            let code = errno
            if code == ENOENT || code == ECONNREFUSED { throw ControlError.notRunning }
            throw ControlError.io("Connecting to Allpaper", code)
        }
        try socket.configure(timeout: 45)
        try socket.write(request)
        return try socket.read(Reply.self)
    }
}

public final class ControlServer {
    private let endpoint: ControlEndpoint
    private let lock: Descriptor
    private let source: DispatchSourceRead

    public init(
        handle: @escaping @MainActor @Sendable (Request) async -> Reply,
        quit: @escaping @MainActor @Sendable () -> Void
    ) throws {
        let endpoint = try ControlEndpoint()
        try endpoint.prepareDirectory()
        let lockFD = open(endpoint.lock, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw ControlError.io("Opening the Allpaper lock", errno) }
        let lock = Descriptor(lockFD)
        if flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EWOULDBLOCK { throw ControlError.serverAlreadyRunning }
            throw ControlError.io("Locking the Allpaper socket", code)
        }

        let listener = try Socket()
        guard fcntl(listener.fd, F_SETFL, O_NONBLOCK) == 0 else {
            throw ControlError.io("Configuring the Allpaper listener", errno)
        }
        if unlink(endpoint.socket) != 0 && errno != ENOENT {
            throw ControlError.io("Removing the previous Allpaper socket", errno)
        }
        guard try withAddress(endpoint.socket, { bind(listener.fd, $0, $1) }) == 0 else {
            throw ControlError.io("Binding the Allpaper socket", errno)
        }
        guard listen(listener.fd, 8) == 0 else {
            let code = errno
            unlink(endpoint.socket)
            throw ControlError.io("Listening for Allpaper commands", code)
        }

        let queue = DispatchQueue(label: "com.gridness.allpaper.control")
        let source = DispatchSource.makeReadSource(fileDescriptor: listener.fd, queue: queue)
        source.setCancelHandler { withExtendedLifetime(listener) {} }
        source.setEventHandler {
            let fd = accept(listener.fd, nil, nil)
            guard fd >= 0 else { return }
            let client = Socket(fd: fd)
            do {
                guard fcntl(fd, F_SETFL, 0) == 0 else {
                    throw ControlError.io("Configuring the Allpaper connection", errno)
                }
                try client.configure(timeout: 2)
                let request = try client.read(Request.self)
                Task { @MainActor in
                    let reply = await handle(request)
                    queue.async {
                        try? client.write(reply)
                        if request.action == .quit && reply.success {
                            Task { @MainActor in quit() }
                        }
                    }
                }
            } catch {
                try? client.write(Reply(error.localizedDescription, success: false))
            }
        }
        self.endpoint = endpoint
        self.lock = lock
        self.source = source
        source.resume()
    }

    deinit {
        withExtendedLifetime(lock) {
            unlink(endpoint.socket)
            source.cancel()
        }
    }
}

private struct ControlEndpoint {
    let directory: String
    var socket: String { directory + "/control.sock" }
    var lock: String { directory + "/control.lock" }

    init() throws {
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard length > 1 else { throw ControlError.invalidEndpoint }
        var bytes = [UInt8](repeating: 0, count: length)
        let written = bytes.withUnsafeMutableBytes {
            confstr(_CS_DARWIN_USER_TEMP_DIR, $0.baseAddress, $0.count)
        }
        guard written == length else { throw ControlError.invalidEndpoint }
        let temporaryDirectory = String(decoding: bytes.dropLast(), as: UTF8.self)
        directory = URL(fileURLWithPath: temporaryDirectory).appendingPathComponent("allpaper").path
    }

    // ASVS 5.3.2. The socket and lock use fixed names in the user's private temporary directory.
    func prepareDirectory() throws {
        if mkdir(directory, 0o700) != 0 && errno != EEXIST {
            throw ControlError.io("Creating the Allpaper control directory", errno)
        }
        var info = stat()
        guard lstat(directory, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              info.st_mode & 0o077 == 0,
              info.st_uid == geteuid() else { throw ControlError.invalidEndpoint }
    }
}

private func withAddress<T>(
    _ path: String,
    _ body: (UnsafePointer<sockaddr>, socklen_t) -> T
) throws -> T {
    var address = sockaddr_un()
    let bytes = path.utf8CString
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard bytes.count <= capacity else { throw ControlError.invalidEndpoint }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { destination in
        bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
    }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

private class Descriptor: @unchecked Sendable {
    let fd: Int32

    init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
}

// An accepted connection moves from the read queue to a single reply writer.
private final class Socket: Descriptor, @unchecked Sendable {
    private static let messageLimit = 16 * 1024

    init() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError.io("Creating an Allpaper socket", errno) }
        super.init(fd)
    }

    init(fd: Int32) { super.init(fd) }

    func configure(timeout: Int) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw ControlError.invalidPeer }
        var duration = timeval(tv_sec: timeout, tv_usec: 0)
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &duration, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &duration, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw ControlError.io("Configuring the Allpaper connection", errno)
        }
    }

    func read<T: Decodable>(_ type: T.Type) throws -> T {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count == 0 { return try JSONDecoder().decode(type, from: data) }
            if count < 0 {
                if errno == EINTR { continue }
                throw ControlError.io("Reading an Allpaper command", errno)
            }
            guard data.count + count <= Self.messageLimit else { throw ControlError.messageTooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    func write<T: Encodable>(_ value: T) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= Self.messageLimit else { throw ControlError.messageTooLarge }
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(fd, bytes.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
                if count <= 0 {
                    if errno == EINTR { continue }
                    throw ControlError.io("Writing an Allpaper command", errno)
                }
                sent += count
            }
        }
        shutdown(fd, SHUT_WR)
    }
}
