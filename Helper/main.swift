import Foundation
import Darwin

private let changes = DispatchQueue(label: "TimeMachineSift.fixed")
private final class Endpoint: NSObject, SiftService {
    let uid: uid_t
    init(uid: uid_t) { self.uid = uid }

    func update(_ operation: String, paths: [String], covered: Bool, deadline: UInt64, reply: @escaping (String) -> Void) {
        let limit = min(DispatchTime(uptimeNanoseconds: deadline), .now() + 70)
        changes.async { [uid] in
            guard DispatchTime.now() < limit else { reply("timeout"); return }
            var console = stat()
            guard geteuid() == 0, uid >= 501, stat("/dev/console", &console) == 0,
                  console.st_uid == uid, let entry = getpwuid(uid), let directory = entry.pointee.pw_dir
            else { reply("denied"); return }
            let home = String(cString: directory)
            var owner = stat()
            guard home.hasPrefix("/Users/"), lstat(home, &owner) == 0, owner.st_uid == uid else { reply("denied"); return }
            do {
                let parent = home + "/.claude/projects"
                let fixed = try Engine.fixed()
                let excluded = covered ? try Engine.excluded([parent]).contains(parent) : false
                let args = try HelperPolicy.arguments(operation, paths: paths, home: home,
                                                      fixed: fixed, covered: covered, parentExcluded: excluded, deadline: limit)
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
                task.arguments = args
                task.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "HOME": "/var/root"]
                task.currentDirectoryURL = URL(fileURLWithPath: "/")
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                let (status, data) = try TimedCommand.run(task, deadline: limit)
                if status == 0 { reply("ok") }
                else if DiskAccess.isPermissionError(String(decoding: data, as: UTF8.self)) { reply("access") }
                else { reply("failed") }
            } catch Failure.timedOut { reply("timeout") }
            catch Failure.protectedTree { reply("protected") }
            catch Failure.changed { reply("changed") }
            catch { reply("failed") }
        }
    }
}

private final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier >= 501 else { return false }
        connection.exportedInterface = NSXPCInterface(with: SiftService.self)
        connection.exportedObject = Endpoint(uid: connection.effectiveUserIdentifier)
        connection.resume()
        return true
    }
}

guard geteuid() == 0, let requirement = ServiceIdentity.requirement(for: ServiceIdentity.client) else { exit(1) }
private let delegate = Delegate()
let listener = NSXPCListener(machServiceName: ServiceIdentity.helper)
listener.setConnectionCodeSigningRequirement(requirement)
listener.delegate = delegate
listener.resume()
dispatchMain()
