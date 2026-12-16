import AppKit
import Darwin
import Foundation

struct ProcessTelemetry: Equatable, Sendable {
    let pid: pid_t
    let residentMemoryMB: Double
    let cpuPercent: Double
    let threadCount: Int
    let uptime: TimeInterval
    let isGhostSuspected: Bool
}

enum GameRunState: Equatable, Sendable {
    case idle
    case launching(version: String)
    case running(version: String, pid: pid_t, startedAt: Date)
    case stopping(version: String, pid: pid_t)
}

enum GameProcessError: LocalizedError {
    case alreadyRunning(pid: pid_t)
    case missingRuntime
    case missingAppBundle(String)
    case invalidInfoPlist
    case failedToLaunch(String)

    var errorDescription: String? {
        switch self {
        case .alreadyRunning(let pid):
            return "Minecraft is already running (PID \(pid))."
        case .missingRuntime:
            return "PearRuntime (libPearRuntime.dylib) was not found in Application Support."
        case .missingAppBundle(let path):
            return "Prepared app bundle not found at \(path)."
        case .invalidInfoPlist:
            return "Could not read CFBundleExecutable from minecraftpe.app/Info.plist."
        case .failedToLaunch(let msg):
            return "Failed to launch Minecraft: \(msg)"
        }
    }
}

@MainActor
final class GameProcessController {
    private var lastSampleCPUNs: UInt64?
    private var lastSampleWall: Date?
    private var ghostDetectedSince: Date?
    private var exitSource: DispatchSourceProcess?

    /// Raise open file descriptor soft limit so Minecraft never hits macOS's default 256 limit.
    static func raiseFileDescriptorLimit() {
        var rl = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &rl) == 0 else { return }
        let target: rlim_t = min(rl.rlim_max, 65536)
        if rl.rlim_cur < target {
            rl.rlim_cur = target
            setrlimit(RLIMIT_NOFILE, &rl)
        }
    }

    /// Detect if a previously launched game process is still alive for this profile.
    func detectRunningProcess(profile: String) -> (pid: pid_t, version: String?)? {
        let pidFile = LauncherPaths.pidFile(for: profile)
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = pid_t(text),
              pid > 1,
              isAlive(pid) else {
            return nil
        }
        guard let procPath = executablePath(for: pid),
              procPath.contains(LauncherPaths.appsDir.path) else {
            return nil
        }
        // Extract version from .../apps/<version>/Payload/minecraftpe.app/...
        let relative = procPath.replacingOccurrences(of: LauncherPaths.appsDir.path + "/", with: "")
        let version = relative.split(separator: "/").first.map(String.init)
        return (pid, version)
    }

    func isAlive(_ pid: pid_t) -> Bool {
        // Reap if this is a direct child that has already exited (prevents zombie sticking around)
        var status: Int32 = 0
        let waited = waitpid(pid, &status, WNOHANG)
        if waited == pid {
            return false
        }
        if kill(pid, 0) != 0 && errno != EPERM {
            return false
        }
        // Check BSD process status so a zombie (SZOMB = 5) is never reported as alive
        var bsd = proc_bsdinfo()
        let bsdSize = MemoryLayout<proc_bsdinfo>.size
        let res = withUnsafeMutablePointer(to: &bsd) { ptr in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr, Int32(bsdSize))
        }
        if res == bsdSize && bsd.pbi_status == UInt32(SZOMB) {
            _ = waitpid(pid, &status, WNOHANG)
            return false
        }
        return true
    }

    func watchExit(pid: pid_t, onExit: @escaping @MainActor () -> Void) {
        stopWatchingExit()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            var status: Int32 = 0
            _ = waitpid(pid, &status, WNOHANG)
            self?.stopWatchingExit()
            onExit()
        }
        exitSource = source
        source.resume()
    }

    func stopWatchingExit() {
        exitSource?.cancel()
        exitSource = nil
    }

    /// Returns true once `pid` owns a visible normal-layer window on screen.
    func hasVisibleWindow(pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            if layer == 0 {
                return true
            }
        }
        return false
    }

    /// Counts all normal-layer (layer 0) windows owned by `pid` across all Spaces and minimized Dock tiles.
    /// Returns 0 when the user has closed the game window via the red X / Cmd+W.
    func normalWindowCount(pid: pid_t) -> Int {
        guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return 1 // fail safe: assume window still exists if WindowServer query failed
        }
        var count = 0
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }
            if let bounds = info[kCGWindowBounds as String] as? [String: Any],
               let w = bounds["Width"] as? Double,
               let h = bounds["Height"] as? Double,
               w >= 100 && h >= 100 {
                count += 1
            }
        }
        return count
    }

    func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let ret = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard ret > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    func launch(appBundle: URL, version: String, profile: String, settings: LauncherSettings) throws -> pid_t {
        if let existing = detectRunningProcess(profile: profile) {
            throw GameProcessError.alreadyRunning(pid: existing.pid)
        }
        guard let runtimeDir = LauncherPaths.resolveRuntimeDir() else {
            throw GameProcessError.missingRuntime
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: appBundle.path) else {
            throw GameProcessError.missingAppBundle(appBundle.path)
        }
        let infoURL = appBundle.appendingPathComponent("Info.plist")
        guard let infoData = try? Data(contentsOf: infoURL),
              let plist = (try? PropertyListSerialization.propertyList(from: infoData, format: nil)) as? [String: Any],
              let execName = plist["CFBundleExecutable"] as? String else {
            throw GameProcessError.invalidInfoPlist
        }
        let executable = appBundle.appendingPathComponent(execName)
        if fm.fileExists(atPath: executable.path), !fm.isExecutableFile(atPath: executable.path) {
            // Heal binaries from earlier v1.0.0–v1.1.1 Catalyst prepares where replaceItemAt preserved 0644.
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let frameworksDir = appBundle.appendingPathComponent("Frameworks", isDirectory: true)
            if let enumerator = fm.enumerator(at: frameworksDir, includingPropertiesForKeys: [.isRegularFileKey]) {
                for case let url as URL in enumerator {
                    if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                       vals.isRegularFile == true,
                       (url.pathExtension == "dylib" || url.deletingLastPathComponent().pathExtension == "framework") {
                        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                    }
                }
            }
        }
        guard fm.isExecutableFile(atPath: executable.path) else {
            throw GameProcessError.failedToLaunch("Executable is missing or not executable: \(executable.path)")
        }

        Self.raiseFileDescriptorLimit()
        try LauncherPaths.ensureProfileDirectories(for: profile)

        let home = LauncherPaths.profileHome(profile)
        let env = settings.buildLaunchEnvironment(home: home, runtimeDir: runtimeDir)

        // Rotate logs so each launch starts fresh while keeping .previous beside it.
        let launchLog = LauncherPaths.launchLog(for: profile)
        let runtimeLog = LauncherPaths.runtimeLog(for: profile)
        for current in [launchLog, runtimeLog] {
            if fm.fileExists(atPath: current.path) {
                let ext = current.pathExtension
                let stem = current.deletingPathExtension().lastPathComponent
                let prev = current.deletingLastPathComponent().appendingPathComponent("\(stem).previous.\(ext)")
                try? fm.removeItem(at: prev)
                try? fm.moveItem(at: current, to: prev)
            }
        }

        let header = "\n=== \(Self.timestampString()) launch \(executable.path) (version \(version), profile \(profile))\n"
        fm.createFile(atPath: launchLog.path, contents: header.data(using: .utf8))

        let pid = try Self.spawnDetached(
            executable: executable.path,
            workingDirectory: appBundle.path,
            environment: env,
            logPath: launchLog.path
        )

        try? "\(pid)".write(to: LauncherPaths.pidFile(for: profile), atomically: true, encoding: .utf8)

        lastSampleCPUNs = nil
        lastSampleWall = nil
        ghostDetectedSince = nil

        return pid
    }

    /// Spawns `minecraftpe` in a fresh detached session (POSIX_SPAWN_SETSID + CLOEXEC_DEFAULT)
    /// so it registers independently with LaunchServices, WindowServer, and GameController.
    private static func spawnDetached(
        executable: String,
        workingDirectory: String,
        environment: [String: String],
        logPath: String
    ) throws -> pid_t {
        let logFD = open(logPath, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard logFD >= 0 else {
            throw GameProcessError.failedToLaunch("Could not open launch.log (errno \(errno)).")
        }
        defer { close(logFD) }

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fileActions, logFD, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, logFD, STDERR_FILENO)
        posix_spawn_file_actions_addchdir_np(&fileActions, workingDirectory)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        // Start a brand-new session (setsid) and close all unrelated parent FDs
        let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)
        posix_spawnattr_setflags(&attr, flags)

        let argvStrings = [executable]
        var cArgv: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
        cArgv.append(nil)
        defer { cArgv.forEach { free($0) } }

        let envStrings = environment.map { "\($0.key)=\($0.value)" }
        var cEnvp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
        cEnvp.append(nil)
        defer { cEnvp.forEach { free($0) } }

        var childPID: pid_t = 0
        let rc = posix_spawn(&childPID, executable, &fileActions, &attr, &cArgv, &cEnvp)
        guard rc == 0, childPID > 0 else {
            throw GameProcessError.failedToLaunch("posix_spawn failed with errno \(rc) (\(String(cString: strerror(rc)))).")
        }
        return childPID
    }

    func focus(pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            if NSApp.isActive {
                NSApp.yieldActivation(to: app)
            }
            app.unhide()
            app.activate(options: [.activateAllWindows])
        }
    }

    /// Graceful stop: Cmd+Q equivalent -> SIGTERM -> SIGKILL fallback.
    func stopGracefully(pid: pid_t, profile: String) async -> Bool {
        if !isAlive(pid) {
            cleanupPidFile(profile: profile)
            return true
        }

        // 1. Ask AppKit / Catalyst app to quit cleanly (saves worlds)
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            kill(pid, SIGTERM)
        }

        if await waitForExit(pid: pid, timeout: 4.0) {
            cleanupPidFile(profile: profile)
            return true
        }

        // 2. Fallback SIGTERM
        kill(pid, SIGTERM)
        if await waitForExit(pid: pid, timeout: 2.5) {
            cleanupPidFile(profile: profile)
            return true
        }

        // 3. Hard SIGKILL so ghost process never blocks relaunch
        kill(pid, SIGKILL)
        _ = await waitForExit(pid: pid, timeout: 1.5)
        cleanupPidFile(profile: profile)
        return !isAlive(pid)
    }

    func forceStop(pid: pid_t, profile: String) async {
        if isAlive(pid) {
            kill(pid, SIGKILL)
            _ = await waitForExit(pid: pid, timeout: 1.5)
        }
        cleanupPidFile(profile: profile)
    }

    func sampleTelemetry(pid: pid_t, startedAt: Date, profile: String) -> ProcessTelemetry? {
        guard isAlive(pid) else { return nil }

        var info = proc_taskinfo()
        let size = MemoryLayout<proc_taskinfo>.size
        let res = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr, Int32(size))
        }
        guard res == size else {
            return ProcessTelemetry(
                pid: pid,
                residentMemoryMB: 0,
                cpuPercent: 0,
                threadCount: 0,
                uptime: Date().timeIntervalSince(startedAt),
                isGhostSuspected: false
            )
        }

        let totalCPUNs = info.pti_total_user + info.pti_total_system
        let now = Date()
        var cpuPercent: Double = 0
        if let prevCPU = lastSampleCPUNs, let prevWall = lastSampleWall {
            let wallDelta = now.timeIntervalSince(prevWall)
            if wallDelta > 0.05 && totalCPUNs >= prevCPU {
                let cpuDeltaSec = Double(totalCPUNs - prevCPU) / 1_000_000_000.0
                cpuPercent = (cpuDeltaSec / wallDelta) * 100.0
            }
        }
        lastSampleCPUNs = totalCPUNs
        lastSampleWall = now

        let memMB = Double(info.pti_resident_size) / 1_048_576.0
        let uptime = now.timeIntervalSince(startedAt)

        // Ghost process heuristic: log ended with "** Unknown exception behavior:" and CPU near 0%
        let ghost = checkGhostCondition(cpuPercent: cpuPercent, uptime: uptime, profile: profile)

        return ProcessTelemetry(
            pid: pid,
            residentMemoryMB: memMB,
            cpuPercent: cpuPercent,
            threadCount: Int(info.pti_threadnum),
            uptime: uptime,
            isGhostSuspected: ghost
        )
    }

    func resetSampling() {
        lastSampleCPUNs = nil
        lastSampleWall = nil
        ghostDetectedSince = nil
    }

    func ghostDuration() -> TimeInterval {
        guard let since = ghostDetectedSince else { return 0 }
        return Date().timeIntervalSince(since)
    }

    private func checkGhostCondition(cpuPercent: Double, uptime: TimeInterval, profile: String) -> Bool {
        guard uptime > 5.0, cpuPercent < 0.8 else {
            ghostDetectedSince = nil
            return false
        }
        let logURL = LauncherPaths.launchLog(for: profile)
        guard let handle = try? FileHandle(forReadingFrom: logURL) else {
            return false
        }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let tailOffset = fileSize > 2048 ? fileSize - 2048 : 0
        try? handle.seek(toOffset: tailOffset)
        let tailData = (try? handle.readToEnd()) ?? Data()
        let tail = String(decoding: tailData, as: UTF8.self)
        let hasExceptionHang = tail.contains("** Unknown exception behavior:") || tail.contains("mutex lock failed")
        if hasExceptionHang {
            if ghostDetectedSince == nil {
                ghostDetectedSince = Date()
            }
            return true
        }
        ghostDetectedSince = nil
        return false
    }

    private func waitForExit(pid: pid_t, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !isAlive(pid) { return true }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return !isAlive(pid)
    }

    private func cleanupPidFile(profile: String) {
        stopWatchingExit()
        try? FileManager.default.removeItem(at: LauncherPaths.pidFile(for: profile))
        resetSampling()
    }

    private static func timestampString() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.string(from: Date())
    }
}
