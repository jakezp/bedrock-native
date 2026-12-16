import AppKit
import Foundation

struct SetupStatus: Equatable, Sendable {
    let cltInstalled: Bool
    let brewPath: String?
    let ipswPath: String?
    let ipswVersion: String?
    let ipswFromBlacktopTap: Bool
    let macPrepared: Bool
    let fairplayAuthorized: Bool
    let appleSignedIn: Bool

    var isBrewInstalled: Bool { brewPath != nil }
    var isIpswReady: Bool { ipswPath != nil && ipswFromBlacktopTap }
    var isReadyForManualIPA: Bool { cltInstalled }
    var isReadyForAppStore: Bool {
        cltInstalled && isIpswReady && macPrepared && fairplayAuthorized && appleSignedIn
    }

    var completedStepCount: Int {
        var n = 0
        if cltInstalled { n += 1 }
        if isBrewInstalled || isIpswReady { n += 1 }
        if isIpswReady { n += 1 }
        if macPrepared { n += 1 }
        if fairplayAuthorized { n += 1 }
        if appleSignedIn { n += 1 }
        return n
    }

    static let empty = SetupStatus(
        cltInstalled: false,
        brewPath: nil,
        ipswPath: nil,
        ipswVersion: nil,
        ipswFromBlacktopTap: false,
        macPrepared: false,
        fairplayAuthorized: false,
        appleSignedIn: false
    )
}

enum SetupStepID: String, CaseIterable, Identifiable, Sendable {
    case clt
    case homebrew
    case ipsw
    case prepareMac
    case fairplayAuth
    case appleSignIn
    case downloadMinecraft

    var id: String { rawValue }
}

enum SetupError: LocalizedError {
    case cancelled
    case wrongAdminPassword
    case missingAppStoreDownload
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Setup step was cancelled."
        case .wrongAdminPassword:
            return "Incorrect macOS administrator password. Please try again."
        case .missingAppStoreDownload:
            return "No local FairPlay authorization was found on this Mac. Open the Mac App Store, sign in with your Apple Account, download any free iPhone or iPad app once, then click Try Again."
        case .commandFailed(let detail):
            return detail
        }
    }
}

struct SetupManager: Sendable {
    static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    static let ipswCandidates = ["/opt/homebrew/bin/ipsw", "/usr/local/bin/ipsw"]

    // MARK: - Environment Detection

    func inspectStatus() -> SetupStatus {
        let fm = FileManager.default

        let cltInstalled = Self.checkCLTInstalled()
        let brewPath = Self.brewCandidates.first { fm.isExecutableFile(atPath: $0) }
        let ipswPath = Self.ipswCandidates.first { fm.isExecutableFile(atPath: $0) }

        var ipswVersion: String?
        var fromBlacktop = false
        if let ipswPath {
            if let out = try? Self.runCapture(executable: ipswPath, arguments: ["version"]),
               let match = out.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                ipswVersion = String(out[match])
            }
            fromBlacktop = Self.isIpswFromBlacktopTap(ipswPath: ipswPath)
        }

        let macPrepared = fm.fileExists(atPath: LauncherPaths.ipswPreparedStateFile.path)

        var fairplayAuth = false
        if let attrs = try? fm.attributesOfItem(atPath: LauncherPaths.ipswAuthFile.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 0 {
            fairplayAuth = true
        }

        let keychainExit = Self.runExitCode(
            executable: "/usr/bin/security",
            arguments: ["find-generic-password", "-s", "ipsw-auth.service"]
        )
        let appleSignedIn = (keychainExit == 0)

        return SetupStatus(
            cltInstalled: cltInstalled,
            brewPath: brewPath,
            ipswPath: ipswPath,
            ipswVersion: ipswVersion,
            ipswFromBlacktopTap: fromBlacktop,
            macPrepared: macPrepared,
            fairplayAuthorized: fairplayAuth,
            appleSignedIn: appleSignedIn
        )
    }

    private static func checkCLTInstalled() -> Bool {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/vtool") {
            return true
        }
        return runExitCode(executable: "/usr/bin/xcrun", arguments: ["--find", "vtool"]) == 0
    }

    private static func isIpswFromBlacktopTap(ipswPath: String) -> Bool {
        let resolved = URL(fileURLWithPath: ipswPath).resolvingSymlinksInPath()
        // Typical Homebrew layout: /opt/homebrew/Cellar/ipsw/<ver>/bin/ipsw
        let cellarVersionDir = resolved.deletingLastPathComponent().deletingLastPathComponent()
        let receipt = cellarVersionDir.appendingPathComponent("INSTALL_RECEIPT.json")
        if let data = try? Data(contentsOf: receipt),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let source = json["source"] as? [String: Any],
           let tap = source["tap"] as? String {
            return tap == "blacktop/tap"
        }
        // Fallback for non-Homebrew binary: verify macho decrypt-ipa exists
        return runExitCode(executable: ipswPath, arguments: ["macho", "decrypt-ipa", "--help"]) == 0
    }

    // MARK: - Step 1: Xcode Command Line Tools

    func triggerCLTInstall() throws {
        let code = Self.runExitCode(executable: "/usr/bin/xcode-select", arguments: ["--install"])
        // Exit code 1 can mean already installed or dialog already open; we verify via polling.
        if code != 0 && !Self.checkCLTInstalled() {
            // Still okay if dialog was already open; caller polls.
        }
    }

    // MARK: - Admin Password Verification + Ephemeral SUDO_ASKPASS

    func verifyAdminPassword(_ password: String) -> Bool {
        do {
            let helper = try EphemeralAskpass(password: password)
            defer { helper.cleanup() }
            let code = Self.runExitCode(
                executable: "/usr/bin/sudo",
                arguments: ["-A", "-k", "-v"],
                extraEnv: ["SUDO_ASKPASS": helper.scriptPath]
            )
            return code == 0
        } catch {
            return false
        }
    }

    // MARK: - Step 2: Install Homebrew

    func installHomebrew(
        adminPassword: String,
        onLog: @escaping @Sendable (String) -> Void
    ) throws {
        guard verifyAdminPassword(adminPassword) else {
            throw SetupError.wrongAdminPassword
        }

        let helper = try EphemeralAskpass(password: adminPassword)
        defer { helper.cleanup() }

        onLog("Downloading and running the official Homebrew installer…")

        // Pre-authorize sudo with our askpass helper, then run Homebrew in non-interactive mode.
        let script = """
        set -e
        /usr/bin/sudo -A -v
        export NONINTERACTIVE=1
        export CI=1
        /bin/bash -c "$(/usr/bin/curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        """

        let code = try Self.runStreaming(
            executable: "/bin/bash",
            arguments: ["-c", script],
            extraEnv: [
                "SUDO_ASKPASS": helper.scriptPath,
                "NONINTERACTIVE": "1"
            ],
            onLine: onLog
        )

        guard code == 0 else {
            throw SetupError.commandFailed("Homebrew installation failed (exit \(code)). Check the log output above.")
        }
    }

    // MARK: - Step 3: Install blacktop/tap/ipsw

    func installIpsw(onLog: @escaping @Sendable (String) -> Void) throws {
        let fm = FileManager.default
        guard let brew = Self.brewCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw SetupError.commandFailed("Homebrew was not found. Complete Step 2 first.")
        }

        // If homebrew-core's ipsw is installed, uninstall it so blacktop/tap's FairPlay build takes over cleanly.
        if let existing = Self.ipswCandidates.first(where: { fm.isExecutableFile(atPath: $0) }),
           !Self.isIpswFromBlacktopTap(ipswPath: existing) {
            onLog("Removing homebrew-core's ipsw (lacks FairPlay support)…")
            _ = try Self.runStreaming(
                executable: brew,
                arguments: ["uninstall", "--ignore-dependencies", "ipsw"],
                onLine: onLog
            )
        }

        onLog("Tapping blacktop/tap…")
        let tapCode = try Self.runStreaming(
            executable: brew,
            arguments: ["tap", "blacktop/tap"],
            onLine: onLog
        )
        if tapCode != 0 {
            throw SetupError.commandFailed("Failed to tap blacktop/tap (exit \(tapCode)).")
        }

        onLog("Trusting blacktop/tap formula…")
        let trustFormula = try Self.runStreaming(
            executable: brew,
            arguments: ["trust", "--formula", "blacktop/tap/ipsw"],
            onLine: onLog
        )
        if trustFormula != 0 {
            // Older/newer brew versions may prefer trusting the tap directly
            _ = try Self.runStreaming(
                executable: brew,
                arguments: ["trust", "blacktop/tap"],
                onLine: onLog
            )
        }

        onLog("Installing blacktop/tap/ipsw…")
        let installCode = try Self.runStreaming(
            executable: brew,
            arguments: ["install", "--formula", "blacktop/tap/ipsw"],
            onLine: onLog
        )
        guard installCode == 0 else {
            throw SetupError.commandFailed("Installing blacktop/tap/ipsw failed (exit \(installCode)).")
        }
    }

    // MARK: - Step 4: Prepare Mac (ipsw download ipa setup)

    func prepareMacForIPA(onLog: @escaping @Sendable (String) -> Void) throws {
        let fm = FileManager.default
        guard let ipsw = Self.ipswCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw SetupError.commandFailed("ipsw is not installed. Complete Step 3 first.")
        }

        onLog("Downloading Apple support files (~300 MB) and registering this Mac…")
        let code = try Self.runStreaming(
            executable: ipsw,
            arguments: ["download", "ipa", "setup"],
            extraEnv: ["NO_COLOR": "1"],
            onLine: onLog
        )
        guard code == 0 else {
            throw SetupError.commandFailed("Preparing this Mac failed (exit \(code)). Check your internet connection and try again.")
        }
    }

    // MARK: - Step 5: Export Local FairPlay Authorization

    func exportFairPlayAuth(
        adminPassword: String,
        onRunnerReady: (@Sendable (PTYRunner) -> Void)? = nil,
        onLog: @escaping @Sendable (String) -> Void
    ) throws {
        let fm = FileManager.default
        guard let ipsw = Self.ipswCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw SetupError.commandFailed("ipsw is not installed. Complete Step 3 first.")
        }
        guard verifyAdminPassword(adminPassword) else {
            throw SetupError.wrongAdminPassword
        }

        let helper = try EphemeralAskpass(password: adminPassword)
        defer { helper.cleanup() }

        onLog("Requesting local FairPlay authorization via ipsw macho export-auth…")

        let runner = PTYRunner()
        onRunnerReady?(runner)
        final class ExportState: @unchecked Sendable {
            let lock = NSLock()
            var passwordAttempts = 0
            var buffer = ""
        }
        let stateBox = ExportState()

        let result = try runner.run(
            executable: ipsw,
            arguments: ["macho", "export-auth"],
            environment: ["SUDO_ASKPASS": helper.scriptPath]
        ) { chunk, activeRunner in
            stateBox.lock.lock()
            stateBox.buffer.append(chunk)
            let tail = String(stateBox.buffer.suffix(300)).lowercased()
            let shouldSendPass = tail.contains("password") && tail.contains(":") && stateBox.passwordAttempts < 2
            if shouldSendPass {
                stateBox.passwordAttempts += 1
                stateBox.buffer = ""
            }
            stateBox.lock.unlock()

            if shouldSendPass {
                activeRunner.sendLine(adminPassword)
                return
            }

            let sanitized = Self.sanitizeLogs(chunk, secrets: [adminPassword])
            for rawLine in sanitized.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
                let text = PTYRunner.cleanDisplayLine(rawLine)
                if !text.isEmpty && !text.lowercased().hasPrefix("password") {
                    onLog(text)
                }
            }
        }

        if runner.wasCancelled {
            throw SetupError.cancelled
        }

        let lowered = result.transcript.lowercased()
        if result.exitCode != 0 {
            if lowered.contains("no authorization") || lowered.contains("never downloaded")
                || lowered.contains("iphone or ipad app") || lowered.contains("sc_info")
                || lowered.contains("not found") || lowered.contains("missing") {
                throw SetupError.missingAppStoreDownload
            }
            if lowered.contains("sorry, try again") || lowered.contains("incorrect password") {
                throw SetupError.wrongAdminPassword
            }
            let lastLine = Self.lastMeaningfulLine(from: Self.sanitizeLogs(result.transcript, secrets: [adminPassword]))
            throw SetupError.commandFailed(lastLine ?? "Exporting FairPlay authorization failed (exit \(result.exitCode)).")
        }
    }

    // MARK: - Step 6: Sign In to Apple Account (with live 2FA callback)

    func signInToAppleAccount(
        appleID: String,
        password: String,
        onRunnerReady: (@Sendable (PTYRunner) -> Void)? = nil,
        onLog: @escaping @Sendable (String) -> Void,
        onNeed2FACode: @escaping @Sendable (_ promptMessage: String) async -> String?
    ) throws {
        let fm = FileManager.default
        guard let ipsw = Self.ipswCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw SetupError.commandFailed("ipsw is not installed. Complete Step 3 first.")
        }

        onLog("Connecting to Apple Account sign-in for \(appleID)…")

        let runner = PTYRunner()
        onRunnerReady?(runner)
        final class SignInState: @unchecked Sendable {
            let lock = NSLock()
            var rolling = ""
            var sentAppleID = false
            var sentPassword = false
            var awaiting2FA = false
            var sent2FACount = 0
            var loggedSigningIn = false
        }
        final class CodeBox: @unchecked Sendable {
            var code: String?
        }
        let stateBox = SignInState()

        // Pass --username directly so ipsw jumps straight to `Password (hidden): ` (and still handle Apple ID prompt as fallback).
        let result = try runner.run(
            executable: ipsw,
            arguments: ["download", "ipa", "signin", "--username", appleID],
            environment: ["NO_COLOR": "1"]
        ) { chunk, activeRunner in
            let sanitized = Self.sanitizeLogs(chunk, secrets: [password])
            for rawLine in sanitized.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
                let text = PTYRunner.cleanDisplayLine(rawLine)
                let lowerLine = text.lowercased()
                if text.isEmpty
                    || lowerLine.hasPrefix("password")
                    || lowerLine.hasPrefix("apple id") {
                    continue
                }
                if lowerLine == "signing in" || lowerLine == "signing in..." {
                    stateBox.lock.lock()
                    let first = !stateBox.loggedSigningIn
                    stateBox.loggedSigningIn = true
                    stateBox.lock.unlock()
                    if first {
                        onLog("Authenticating with Apple (computing FairPlay token — may take 15–45 seconds)…")
                    }
                    continue
                }
                onLog(text)
            }

            stateBox.lock.lock()
            stateBox.rolling.append(chunk)
            if stateBox.rolling.count > 1200 {
                stateBox.rolling = String(stateBox.rolling.suffix(1200))
            }
            let lower = PTYRunner.cleanDisplayLine(stateBox.rolling).lowercased()

            var action: String?
            if !stateBox.sentAppleID && (lower.contains("apple id:") || lower.contains("username:") || lower.contains("email:")) {
                stateBox.sentAppleID = true
                stateBox.rolling = ""
                action = "appleid"
            } else if !stateBox.sentPassword && lower.contains("password") && lower.contains(":") {
                // Matches both `Password (hidden): ` (ipsw 3.1.759+) and `Password: `
                stateBox.sentPassword = true
                stateBox.rolling = ""
                action = "password"
            } else if !stateBox.awaiting2FA && stateBox.sent2FACount < 3 && (
                lower.contains("verification code")
                || lower.contains("2fa")
                || lower.contains("two-factor")
                || lower.contains("6-digit")
                || lower.contains("security code")
            ) && (lower.contains(":") || lower.contains("enter")) {
                stateBox.awaiting2FA = true
                stateBox.sent2FACount += 1
                let promptMsg = Self.lastMeaningfulLine(from: sanitized)
                    ?? "Enter the 6-digit verification code sent to your trusted Apple device."
                stateBox.rolling = ""
                action = "2fa:\(promptMsg)"
            }
            stateBox.lock.unlock()

            if action == "appleid" {
                onLog("Submitting Apple ID…")
                activeRunner.sendLine(appleID)
            } else if action == "password" {
                onLog("Submitting password to Apple…")
                activeRunner.sendLine(password)
            } else if let action, action.hasPrefix("2fa:") {
                let promptMsg = String(action.dropFirst(4))
                onLog("Apple requested a 6-digit verification code…")
                let sem = DispatchSemaphore(value: 0)
                let box = CodeBox()
                Task {
                    box.code = await onNeed2FACode(promptMsg)
                    sem.signal()
                }
                sem.wait()

                stateBox.lock.lock()
                stateBox.awaiting2FA = false
                stateBox.lock.unlock()

                if let code = box.code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
                    onLog("Submitting verification code…")
                    activeRunner.sendLine(code)
                } else {
                    activeRunner.cancel()
                }
            }
        }

        if runner.wasCancelled {
            throw SetupError.cancelled
        }

        if result.exitCode != 0 {
            let clean = Self.sanitizeLogs(result.transcript, secrets: [password])
            let lower = clean.lowercased()
            if lower.contains("another ipsw download is using the saved state") {
                throw SetupError.commandFailed("Another ipsw process is still running. Wait a moment or close other ipsw processes, then try again.")
            }
            if lower.contains("incorrect") || lower.contains("invalid") || lower.contains("wrong") || lower.contains("bad password") || lower.contains("authentication failed") {
                throw SetupError.commandFailed("Apple rejected the sign-in. Double-check your Apple ID, password, or verification code and try again.")
            }
            let detail = Self.lastMeaningfulLine(from: clean) ?? "Apple Account sign-in failed (exit \(result.exitCode))."
            throw SetupError.commandFailed(detail)
        }
    }

    // MARK: - Helpers

    static func openMacAppStore() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/App Store.app"))
    }

    private static func sanitizeLogs(_ text: String, secrets: [String]) -> String {
        var result = text
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: "••••••••")
        }
        return result
    }

    private static func lastMeaningfulLine(from text: String) -> String? {
        let lines = text.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { PTYRunner.cleanDisplayLine($0) }
        return lines.last(where: {
            let l = $0.lowercased()
            return !$0.isEmpty && !l.hasPrefix("password") && !l.hasPrefix("apple id") && l != "signing in"
        })
    }

    private static func runStreaming(
        executable: String,
        arguments: [String],
        extraEnv: [String: String] = [:],
        onLine: @escaping @Sendable (String) -> Void
    ) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let defaultPath = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = env["PATH"].map { "\(defaultPath):\($0)" } ?? defaultPath
        env["NO_COLOR"] = "1"
        for (k, v) in extraEnv { env[k] = v }
        p.environment = env

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice

        try p.run()

        let handle = pipe.fileHandleForReading
        var pending = Data()

        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let nl = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let slice = pending.prefix(upTo: nl)
                pending.removeSubrange(...nl)
                let raw = String(decoding: slice, as: UTF8.self)
                let clean = PTYRunner.stripANSI(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    onLine(clean)
                }
            }
        }
        if !pending.isEmpty {
            let clean = PTYRunner.stripANSI(String(decoding: pending, as: UTF8.self))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                onLine(clean)
            }
        }

        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func runCapture(executable: String, arguments: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func runExitCode(executable: String, arguments: [String], extraEnv: [String: String] = [:]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if !extraEnv.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnv { env[k] = v }
            p.environment = env
        }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }
}

/// Ephemeral `SUDO_ASKPASS` script & secret file (0700/0600) stored in a private temp directory
/// and deleted immediately when the operation finishes. Never logged or persisted.
private final class EphemeralAskpass {
    private let dir: URL
    let scriptPath: String

    init(password: String) throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("bn-askpass-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.dir = tempDir

        let passURL = tempDir.appendingPathComponent("secret", isDirectory: false)
        try Data((password + "\n").utf8).write(to: passURL)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passURL.path)

        let scriptURL = tempDir.appendingPathComponent("askpass.sh", isDirectory: false)
        let scriptContent = "#!/bin/sh\n/bin/cat \"\(passURL.path)\"\n"
        try Data(scriptContent.utf8).write(to: scriptURL)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        self.scriptPath = scriptURL.path
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: dir)
    }

    deinit {
        cleanup()
    }
}
