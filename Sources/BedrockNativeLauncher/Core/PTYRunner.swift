import Foundation

/// Runs interactive CLI tools (like `ipsw` or `sudo`) inside a real macOS controlling terminal
/// via `/usr/bin/script -q /dev/null`, allowing SwiftUI sheets to feed passwords and 2FA codes
/// while streaming sanitized output in real time.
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
        if process.isRunning {
            process.terminate()
        }
    }

    var wasCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    static func stripANSI(_ input: String) -> String {
        // Strip CSI/OSC ANSI escape sequences and control noise while keeping newlines.
        let pattern = #"\u{001B}(?:\[[0-?]*[ -/]*[@-~]|\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\)|[@-Z\\-_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        let stripped = regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
        return stripped
            .replacingOccurrences(of: "\u{0004}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
    }
}
