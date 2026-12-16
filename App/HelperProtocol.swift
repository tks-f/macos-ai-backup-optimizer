import Foundation
import Security

@objc(TimeMachineSiftService)
protocol SiftService {
    func update(_ operation: String, paths: [String], covered: Bool, deadline: UInt64, reply: @escaping (String) -> Void)
}

enum ServiceIdentity {
    static let client = "io.github.tks-f.TimeMachineOptimizer"
    static let helper = client + ".helper"

    // Derive the team from our own signature. Both ends must be hardened Developer ID binaries.
    static func requirement(for peer: String) -> String? {
        var code: SecCode?
        var info: CFDictionary?
        var file: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { return nil }
        let base = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        let own = peer == client ? helper : client
        let check = base + " and identifier \"\(own)\""
        guard SecRequirementCreateWithString(check as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return nil }
        return base + " and identifier \"\(peer)\""
    }
}

enum HelperPolicy {
    static func arguments(_ operation: String, paths: [String], home: String,
                          fixed: Set<String>, covered: Bool, parentExcluded: Bool,
                          deadline: DispatchTime = .now() + 60) throws -> [String] {
        let adding = ["add", "addFull", "folder"].contains(operation)
        guard adding || ["remove", "prune"].contains(operation),
              !paths.isEmpty, paths.count <= 100, Set(paths).count == paths.count,
              home != "/", inspect(home) == .present, Engine.isDirectory(home)
        else { throw Failure.changed }
        if adding && ExclusionPolicy.outermost(Set(paths)).count != paths.count { throw Failure.changed }
        let parent = home + "/.claude/projects"
        if covered {
            guard !adding, fixed.contains(parent), parentExcluded,
                  inspect(parent) == .present, Engine.isDirectory(parent) else { throw Failure.changed }
        }
        for path in paths {
            guard path.utf8.count < Int(PATH_MAX), path.hasPrefix(home + "/"),
                  inspect(path) == (operation == "prune" ? .missing : .present),
                  fixed.contains(path) == !adding else { throw Failure.changed }
            if covered && !ProjectConsolidation.isLegacy(path, parent: parent) { throw Failure.changed }
            if operation == "folder" {
                guard ExclusionPolicy.folderLocation(path, home: home),
                      ExclusionPolicy.safeTree(path, deadline: deadline) else { throw Failure.protectedTree }
            } else if adding {
                guard ExclusionPolicy.tool(path, home: home, full: operation == "addFull") else { throw Failure.changed }
            }
        }
        // Recheck the first entries after potentially slow directory enumeration.
        let required: PathState = operation == "prune" ? .missing : .present
        guard paths.allSatisfy({ inspect($0) == required }) else { throw Failure.changed }
        guard DispatchTime.now() < deadline else { throw Failure.timedOut }
        return [adding ? "addexclusion" : "removeexclusion", "-p"] + paths
    }
}

// A request can spend time waiting in the serial queue. Never start an expired
// write. Stop the child before returning a timeout and always verify by rescan.
enum TimedCommand {
    static func run(_ task: Process, deadline: DispatchTime) throws -> (Int32, Data) {
        let pipe = Pipe()
        task.standardError = pipe
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        guard DispatchTime.now() < deadline else { throw Failure.timedOut }
        try task.run()
        let reader = pipe.fileHandleForReading
        let output = Output()
        let drained = DispatchGroup()
        DispatchQueue.global().async(group: drained) {
            output.data = reader.readDataToEndOfFile()
        }
        if done.wait(timeout: deadline) == .timedOut {
            if task.isRunning { task.terminate() }
            if done.wait(timeout: .now() + 1) == .timedOut && task.isRunning {
                kill(task.processIdentifier, SIGKILL)
            }
            task.waitUntilExit()
            throw Failure.timedOut
        }
        guard drained.wait(timeout: deadline) == .success else { throw Failure.timedOut }
        return (task.terminationStatus, output.data)
    }

    private final class Output: @unchecked Sendable {
        var data = Data()
    }
}
