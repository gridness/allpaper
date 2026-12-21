// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Darwin
import ExtensionFoundation
import Foundation
import IOSurface
import ObjectiveC
import OSLog
import QuartzCore
import Security

private let log = Logger(subsystem: NativeWallpaperFiles.provider, category: "wallpaper")

@main
final class AllpaperWallpaperExtension: NSObject, AppExtension {
    private let framework = dlopen(
        "/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit",
        RTLD_NOW
    )

    override required init() { super.init() }

    var configuration: some AppExtensionConfiguration {
        ConnectionHandler { [available = framework != nil] connection in
            available && WallpaperConnection.accept(connection)
        }
    }
}

private enum WallpaperConnection {
    static func accept(_ connection: NSXPCConnection) -> Bool {
        guard isWallpaperAgent(connection) else {
            log.error("WallpaperAgent identity check failed.")
            return false
        }
        let interface = NSXPCInterface(with: WallpaperExtensionXPCProtocol.self)
        let arguments: [(String, Int, Bool, String)] = [
            ("acquireWithId:request:reply:", 0, false, "WallpaperIDXPC"),
            ("acquireWithId:request:reply:", 1, false, "WallpaperCreationRequestXPC"),
            ("acquireWithId:request:reply:", 0, true, "WallpaperRemoteContextXPC"),
            ("updateWithId:request:reply:", 0, false, "WallpaperIDXPC"),
            ("updateWithId:request:reply:", 1, false, "WallpaperUpdateRequestXPC"),
            ("invalidateWithId:reply:", 0, false, "WallpaperIDXPC"),
            ("snapshotWithId:reply:", 0, false, "WallpaperIDXPC"),
            ("snapshotWithId:reply:", 0, true, "WallpaperSnapshotXPC"),
            ("provideSettingsViewModelsWithContentTypes:reply:", 0, false, "WallpaperContentTypeSetXPC"),
            ("selectedChoicesDidChangeFor:reply:", 0, false, "WallpaperChoiceIDsXPC"),
            ("isChoiceDownloadedWith:reply:", 0, false, "WallpaperChoiceIDXPC"),
            ("canSkipShuffledContentWithId:reply:", 0, false, "WallpaperIDXPC"),
        ]
        for (selector, index, ofReply, className) in arguments {
            guard let type = NSClassFromString(className) else {
                log.error("Native wallpaper request type unavailable: \(className, privacy: .public)")
                return false
            }
            interface.setClasses(
                NSSet(object: type) as! Set<AnyHashable>, for: NSSelectorFromString(selector),
                argumentIndex: index, ofReply: ofReply
            )
        }
        connection.exportedInterface = interface
        connection.exportedObject = WallpaperHandler()
        connection.resume()
        return true
    }

    private static func isWallpaperAgent(_ connection: NSXPCConnection) -> Bool {
        // The audit token comes from XPC. A process name or a PID alone can be impersonated.
        guard connection.effectiveUserIdentifier == geteuid(),
              connection.responds(to: NSSelectorFromString("auditToken")) else { return false }
        guard let task = SecTaskCreateWithAuditToken(nil, connection.auditToken),
              SecTaskCopySigningIdentifier(task, nil) as String? == "com.apple.wallpaper.agent" else { return false }
        // WallpaperAgent is a platform binary. Check its private host entitlement,
        // which macOS only grants to the wallpaper service.
        let hostEntitlement = "com.apple.private.wallpaper.extension-host" as CFString
        return SecTaskCopyValueForEntitlement(task, hostEntitlement, nil) as? Bool == true
    }
}

private final class WallpaperHandler: NSObject, WallpaperExtensionXPCProtocol {
    func acquire(withId identifier: Any?, request: Any?, reply: @escaping (Any?, (any Error)?) -> Void) {
        let handle = WallpaperRequest.handle(identifier)
        DispatchQueue.main.async {
            do {
                let request = try WallpaperRequest(request)
                let context = try WallpaperPlayback.shared.context(for: request, handle: handle)
                guard let result = WallpaperReply.context(context) else { throw RendererError.responseUnavailable }
                reply(result, nil)
            } catch {
                log.error("Cannot supply the native wallpaper context: \(error.localizedDescription, privacy: .public)")
                reply(nil, error)
            }
        }
    }

    func update(withId identifier: Any?, request: Any?, reply: @escaping ((any Error)?) -> Void) {
        // Desktop and lock-screen requests present the same frames. Changing presentation
        // mode neither seeks nor pauses the player.
        reply(nil)
    }

    func invalidate(withId identifier: Any?, reply: @escaping ((any Error)?) -> Void) {
        let handle = WallpaperRequest.handle(identifier)
        DispatchQueue.main.async {
            if let handle { WallpaperPlayback.shared.invalidate(handle: handle) }
            reply(nil)
        }
    }

    func snapshot(withId identifier: Any?, reply: @escaping (Any?, (any Error)?) -> Void) {
        Task { @MainActor in
            let snapshot = await WallpaperPlayback.shared.snapshot().flatMap(WallpaperReply.snapshot)
            reply(snapshot, snapshot == nil ? RendererError.responseUnavailable : nil)
        }
    }

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping (Any?, (any Error)?) -> Void) {
        // Allpaper owns its selection through the menu and CLI.
        reply(nil, nil)
    }

    func selectedChoicesDidChange(for choices: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
    func isChoiceDownloaded(with choice: Any?, reply: @escaping (Bool, (any Error)?) -> Void) { reply(true, nil) }
    func canSkipShuffledContent(withId identifier: Any?, reply: @escaping (Bool, (any Error)?) -> Void) { reply(false, nil) }
    func handleNotification(withNamed name: Any?, reply: @escaping ((any Error)?) -> Void) { reply(nil) }
}

struct WallpaperRequest {
    let id: UUID
    let size: CGSize
    let display: UInt32
    let preview: Bool

    init(_ message: Any?) throws {
        guard let message, let value = Mirror(reflecting: message).children.first?.value,
              let descriptor = Self.field("descriptor", in: value),
              let data = Self.field("configuration", in: descriptor) as? Data,
              let text = String(data: data, encoding: .utf8), let id = UUID(uuidString: text),
              let destination = Self.field("destination", in: value),
              let size = Self.field("size", in: destination) as? CGSize,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 32768, size.height <= 32768 else { throw RendererError.invalidRequest }
        self.id = id
        self.size = size
        display = Self.field("directDisplayID", in: destination) as? UInt32 ?? 0
        preview = Self.field("isPreview", in: value) as? Bool ?? false
    }

    static func handle(_ identifier: Any?) -> UUID? {
        var current: Any? = identifier
        for _ in 0..<4 {
            guard let value = current else { return nil }
            if let id = value as? UUID { return id }
            current = Mirror(reflecting: value).children.first?.value
        }
        return nil
    }

    private static func field(_ label: String, in value: Any) -> Any? {
        Mirror(reflecting: value).children.first { $0.label == label }?.value
    }
}

private enum WallpaperReply {
    static func context(_ context: CAContext) -> AnyObject? {
        box("WallpaperRemoteContextXPC", ivar: "box", value: context.contextId)
    }

    static func snapshot(_ surface: IOSurfaceRef) -> AnyObject? {
        let reference = Unmanaged.passRetained(surface)
        guard let result = box("WallpaperSnapshotXPC", ivar: "rawValue", value: reference.toOpaque()) else {
            reference.release()
            return nil
        }
        return result
    }

    private static func box<T>(_ name: String, ivar: String, value: T) -> AnyObject? {
        // Both private response classes hold one inline value. Require the expected
        // ivar and its exact location before writing it.
        guard let type = NSClassFromString(name), let field = class_getInstanceVariable(type, ivar),
              ivar_getOffset(field) == MemoryLayout<UnsafeRawPointer>.size,
              class_getInstanceSize(type) == 2 * MemoryLayout<UnsafeRawPointer>.size,
              let instance = class_createInstance(type, 0) else { return nil }
        let object = instance as AnyObject
        Unmanaged.passUnretained(object).toOpaque().advanced(by: ivar_getOffset(field))
            .storeBytes(of: value, as: T.self)
        return object
    }
}

enum RendererError: LocalizedError {
    case invalidRequest, mediaUnavailable, contextUnavailable, responseUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidRequest: "Allpaper could not read the native wallpaper request."
        case .mediaUnavailable: "The renderer cannot read Allpaper's staged wallpaper."
        case .contextUnavailable: "macOS did not supply a remote wallpaper context."
        case .responseUnavailable: "This version of macOS could not receive the wallpaper context."
        }
    }
}
