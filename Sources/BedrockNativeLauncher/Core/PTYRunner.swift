import Darwin
import Foundation

/// Runs interactive CLI tools (like `ipsw` or `sudo`) inside a real macOS controlling terminal
/// via `/usr/bin/script -q /dev/null`, allowing SwiftUI sheets to feed passwords and 2FA codes
/// while streaming sanitized output in real time and reliably killing the full child tree on cancel.
final class PTYRunner: @unchecked Sendable {
    private let process = Process()
    private let inputPipe = Pipe()
    private let outputPipe = Pipe()
    private let lock = NSLock()
    private var closedInput = false
    private var cancelled = false

    func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        onOutput: @escaping @Sendable (_ chunk: String, _ runner: PTYRunner) -> Void
    ) throws -> (exitCode: Int32, transcript: String) {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", executable] + arguments

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["NO_COLOR"] = "1"
        env["CLICOLOR"] = "0"
        let defaultPath = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(defaultPath):\(existing)"
        } else {
            env["PATH"] = defaultPath
        }
        if let extra = environment {
            for (k, v) in extra {
                env[k] = v
            }
        }
        process.environment = env
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try process.run()

        let readHandle = outputPipe.fileHandleForReading
        var fullTranscript = ""

        while true {
            let data = readHandle.availableData
            if data.isEmpty { break }
            let raw = String(decoding: data, as: UTF8.self)
            let cleaned = Self.stripANSI(raw)
            if !cleaned.isEmpty {
                fullTranscript.append(cleaned)
                onOutput(cleaned, self)
            }
        }

        process.waitUntilExit()
        closeInput()

        return (process.terminationStatus, fullTranscript)
    }

    func sendLine(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !closedInput else { return }
        if let data = (text + "\n").data(using: .utf8) {
            try? inputPipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    func closeInput() {
        lock.lock()
        defer { lock.unlock() }
        guard !closedInput else { return }
        closedInput = true
        try? inputPipe.fileHandleForWriting.close()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        closeInput()

        guard process.isRunning else { return }
        let rootPID = process.processIdentifier
        let descendants = Self.descendantPIDs(of: rootPID)

        // Terminate child processes (e.g. ipsw, sudo) first so locks like online.lock are released immediately.
        for pid in descendants.reversed() {
            Darwin.kill(pid, SIGTERM)
        }
        process.terminate()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            for pid in descendants.reversed() {
                if Darwin.kill(pid, 0) == 0 {
                    Darwin.kill(pid, SIGKILL)
                }
            }
            if Darwin.kill(rootPID, 0) == 0 {
                Darwin.kill(rootPID, SIGKILL)
            }
        }
    }

    var wasCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private static func descendantPIDs(of parent: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var queue: [pid_t] = [parent]
        while let current = queue.first {
            queue.removeFirst()
            let count = proc_listchildpids(current, nil, 0)
            guard count > 0 else { continue }
            var pids = [pid_t](repeating: 0, count: Int(count))
            let actualBytes = proc_listchildpids(current, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.size
            for i in 0..<max(0, actualCount) {
                let child = pids[i]
                if child > 0 && !result.contains(child) {
                    result.append(child)
                    queue.append(child)
                }
            }
        }
        return result
    }

    static func stripANSI(_ input: String) -> String {
        let pattern = #"\u{001B}(?:\[[0-?]*[ -/]*[@-~]|\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\)|[@-Z\\-_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        let stripped = regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
        return stripped
            .replacingOccurrences(of: "\u{0004}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// Removes ANSI escapes and Unicode braille spinner glyphs (U+2800..U+28FF) used by CLI spinners.
    static func cleanDisplayLine(_ input: String) -> String {
        let noANSI = stripANSI(input)
        let scalars = noANSI.unicodeScalars.filter { scalar in
            !(scalar.value >= 0x2800 && scalar.value <= 0x28FF) && scalar.value != 0x0D
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
