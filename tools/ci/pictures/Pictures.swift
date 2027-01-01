import Foundation

enum Pictures {
    enum Failure: Error, Equatable { case arguments, stopped, task(String, Int32), archive(String) }

    static func report(_ label: String) {
        var values = ["current", "peak", "max"].compactMap { key -> String? in
            guard let bytes = try? String(contentsOfFile: "/sys/fs/cgroup/memory." + key, encoding: .utf8),
                  let n = Int(bytes.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            return "\(key)=\(n / 1_048_576) MiB"
        }
        if let stat = try? String(contentsOfFile: "/sys/fs/cgroup/memory.stat", encoding: .utf8) {
            values += memoryBreakdown(stat)
        }
        FileHandle.standardError.write(Data(("Pictures \(label) " + values.joined(separator: " ") + "\n").utf8))
    }

    // These are simultaneous readings. Do not subtract today's file
    // cache from a high-water mark measured at a different time.
    static func memoryBreakdown(_ stat: String) -> [String] {
        stat.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ")
            guard fields.count == 2, ["anon", "file", "kernel", "shmem"].contains(String(fields[0])),
                  let n = UInt64(fields[1]) else { return nil }
            return "\(fields[0])=\(n / 1_048_576) MiB"
        }
    }

    static func stage(in directory: URL) throws {
        let files = FileManager.default
        for (source, name, target) in [
            ("apple-packages", "shaker_macos_application.zip", "macos/shaker.zip"),
            ("simulator", "shaker_ios_sim_application.ipa", "ios/shaker.ipa"),
        ] {
            let archive = directory.appendingPathComponent(source + "/" + name)
            let destination = directory.appendingPathComponent("proof-apps/" + target)
            let attributes = try files.attributesOfItem(atPath: archive.path)
            guard (attributes[.type] as? FileAttributeType) == .typeRegular,
                  let bytes = attributes[.size] as? NSNumber, bytes.intValue > 0 else {
                throw Failure.archive(name)
            }
            let folder = destination.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            guard try files.contentsOfDirectory(atPath: folder.path).isEmpty else { throw Failure.archive(name) }
            try files.copyItem(at: archive, to: destination)
            print("Picturing \(source)/\(name) (\(bytes) bytes)")
        }
    }

    static func child(_ arguments: [String]) -> Process {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        #if os(Linux)
        // The coordinator handles cancellation with Dispatch sources. Give
        // both children normal signal dispositions and an unblocked mask.
        child.arguments = ["--default-signal=INT,TERM"] + arguments
        #else
        child.arguments = arguments
        #endif
        child.standardInput = FileHandle.nullDevice
        return child
    }

    /// Finish the Mac first. A new simulator keeps the shared drawing
    /// queue busy even after bootstatus and app installation complete.
    static func applePictures(kind: String) throws -> [(String, Process)] {
        guard kind == "full" || kind == "quick" else { throw Failure.arguments }
        return ["macos", "ios"].map { platform in
            let task = child(["tools/ci/proof.sh", "--stage", "shoot", "--platform", platform,
                              "--kind", kind, "--apps", ".ci/proof-apps", "--review",
                              ".ci/proof-parts/proof-part-" + platform])
            return (platform, task)
        }
    }

    static func shootApple(kind: String, run: ([(String, Process)]) throws -> Void) throws {
        for job in try applePictures(kind: kind) {
            uptime()
            defer { uptime() }
            try run([job])
        }
    }

    private static func uptime() {
        let task = child(["uptime"])
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            report("Load average unavailable")
        }
    }

    /// Use the child's group only if it owns one. Never signal the runner's group.
    private static func stop(_ child: Process) {
        guard child.isRunning else { return }
        let pid = child.processIdentifier
        guard pid > 1 else { return }
        let target = getpgid(pid) == pid ? -pid : pid
        kill(target, SIGTERM)
        let timer = DispatchWorkItem {
            if child.isRunning { kill(target, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timer)
        child.waitUntilExit()
        timer.cancel()
    }

    /// Both must finish before the next stage. Set up signal handlers after
    /// launch so the children on Darwin inherit normal signal dispositions.
    static func join(_ jobs: [(String, Process)], wake: DispatchSemaphore,
                     launched: () -> Void = {}) throws {
        let start = ContinuousClock.now
        defer { report("finished after \(start.duration(to: .now))") }
        var running = [(String, Process)]()
        defer { for (_, task) in running { stop(task) } }
        for (label, task) in jobs {
            task.terminationHandler = { _ in wake.signal() }
            report("starting " + label)
            try task.run()
            running.append((label, task))
        }
        launched()
        while !running.isEmpty {
            wake.wait()
            guard let index = running.firstIndex(where: { !$0.1.isRunning }) else { throw Failure.stopped }
            let (label, task) = running.remove(at: index)
            task.waitUntilExit()
            report("\(label) after \(start.duration(to: .now)), exit \(task.terminationStatus)")
            guard task.terminationReason == .exit, task.terminationStatus == 0 else {
                throw Failure.task(label, task.terminationStatus)
            }
        }
    }
}
