import Foundation
import ServiceManagement

enum HelperClient {
    static let service = SMAppService.daemon(plistName: ServiceIdentity.helper + ".plist")
    static var signed: Bool { ServiceIdentity.requirement(for: ServiceIdentity.helper) != nil }
    static var ready: Bool { signed && service.status == .enabled }

    // Called only from the background mutation task. Never retry an uncertain write.
    static func update(_ action: Action, paths: [String], covered: Bool, full: Bool) throws {
        guard let requirement = ServiceIdentity.requirement(for: ServiceIdentity.helper),
              service.status == .enabled else { throw Failure.helper }
        let connection = NSXPCConnection(machServiceName: ServiceIdentity.helper, options: .privileged)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: SiftService.self)
        let result = Response()
        connection.interruptionHandler = { result.finish("offline") }
        connection.invalidationHandler = { result.finish("offline") }
        connection.resume()
        defer { connection.invalidate() }
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in result.finish("offline") }) as? SiftService
        else { throw Failure.helper }
        let operation: String
        switch action {
        case .prune: operation = "prune"
        case .remove: operation = "remove"
        case .folder: operation = "folder"
        case .add: operation = full ? "addFull" : "add"
        }
        let deadline = (DispatchTime.now() + 70).uptimeNanoseconds
        proxy.update(operation, paths: paths, covered: covered, deadline: deadline) { result.finish($0) }
        switch try result.wait() {
        case "ok": return
        case "changed": throw Failure.changed
        case "timeout": throw Failure.timedOut
        case "protected": throw Failure.protectedTree
        case "access": throw Failure.helperAccess
        case "offline": throw Failure.helper
        default: throw Failure.verification
        }
    }

    private final class Response: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var value: String?
        func finish(_ answer: String) {
            lock.lock()
            defer { lock.unlock() }
            if value == nil { value = answer; done.signal() }
        }
        func wait() throws -> String {
            guard done.wait(timeout: .now() + 90) == .success else { throw Failure.timedOut }
            lock.lock()
            defer { lock.unlock() }
            guard let value else { throw Failure.helper }
            return value
        }
    }
}
