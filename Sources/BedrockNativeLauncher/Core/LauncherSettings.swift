import Foundation

struct LauncherSettings: Equatable, Sendable {
    static let allowedFrameLimits: [Int] = [0, 30, 60, 90, 120, 144, 165, 240]

    var vsync: Bool = true
    var frameLimit: Int = 0
    var storeFront: String = Locale.current.region?.identifier.uppercased() ?? "US"
    var selectedVersion: String? = nil
    var selectedProfile: String = "poc"

    // Blockintosh native shim controls
    var nativeScale: Bool = true
    var engineResize: Bool = true
    var resizeRecovery: Bool = true
    var pointerLock: Bool = true
    var fullscreenGrab: Bool = true
    var invertScroll: Bool = false
    var quietKeys: Bool = true
    var systemPointer: Bool = true
    var controllerCompat: Bool = true
    var keepActive: Bool = true
    var cleanExit: Bool = true
    var autoReapGhostProcess: Bool = true
    var diagnostics: Bool = false
    var customEnvText: String = ""

    static func load() -> LauncherSettings {
        var s = LauncherSettings()
        guard let data = try? Data(contentsOf: LauncherPaths.settingsFile),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return s
        }
        if let v = dict["iosVSync"] as? Bool { s.vsync = v }
        if let fps = dict["iosFrameLimit"] as? Int, allowedFrameLimits.contains(fps) { s.frameLimit = fps }
        if let sf = dict["iosStoreFront"] as? String, sf.count == 2 { s.storeFront = sf.uppercased() }
        if let ver = dict["nativeSelectedVersion"] as? String, !ver.isEmpty { s.selectedVersion = ver }
        if let prof = dict["nativeSelectedProfile"] as? String, !prof.isEmpty { s.selectedProfile = prof }
        if let b = dict["nativeScale"] as? Bool { s.nativeScale = b }
        if let b = dict["nativeEngineResize"] as? Bool { s.engineResize = b }
        if let b = dict["nativeResizeRecovery"] as? Bool { s.resizeRecovery = b }
        if let b = dict["nativePointerLock"] as? Bool { s.pointerLock = b }
        if let b = dict["nativeFullscreenGrab"] as? Bool { s.fullscreenGrab = b }
        if let b = dict["nativeInvertScroll"] as? Bool { s.invertScroll = b }
        if let b = dict["nativeQuietKeys"] as? Bool { s.quietKeys = b }
        if let b = dict["nativeSystemPointer"] as? Bool { s.systemPointer = b }
        if let b = dict["nativeControllerCompat"] as? Bool { s.controllerCompat = b }
        if let b = dict["nativeKeepActive"] as? Bool { s.keepActive = b }
        if let b = dict["nativeCleanExit"] as? Bool { s.cleanExit = b }
        if let b = dict["nativeAutoReapGhost"] as? Bool { s.autoReapGhostProcess = b }
        if let b = dict["nativeDiagnostics"] as? Bool { s.diagnostics = b }
        if let env = dict["nativeCustomEnv"] as? String { s.customEnvText = env }
        return s
    }

    func save() {
        let fm = FileManager.default
        let file = LauncherPaths.settingsFile
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)

        var dict: [String: Any] = [:]
        if let data = try? Data(contentsOf: file),
           let existing = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            dict = existing
        }

        dict["iosVSync"] = vsync
        dict["iosFrameLimit"] = frameLimit
        dict["iosStoreFront"] = storeFront.uppercased()
        if let selectedVersion {
            dict["nativeSelectedVersion"] = selectedVersion
        } else {
            dict.removeValue(forKey: "nativeSelectedVersion")
        }
        dict["nativeSelectedProfile"] = selectedProfile
        dict["nativeScale"] = nativeScale
        dict["nativeEngineResize"] = engineResize
        dict["nativeResizeRecovery"] = resizeRecovery
        dict["nativePointerLock"] = pointerLock
        dict["nativeFullscreenGrab"] = fullscreenGrab
        dict["nativeInvertScroll"] = invertScroll
        dict["nativeQuietKeys"] = quietKeys
        dict["nativeSystemPointer"] = systemPointer
        dict["nativeControllerCompat"] = controllerCompat
        dict["nativeKeepActive"] = keepActive
        dict["nativeCleanExit"] = cleanExit
        dict["nativeAutoReapGhost"] = autoReapGhostProcess
        dict["nativeDiagnostics"] = diagnostics
        dict["nativeCustomEnv"] = customEnvText

        guard let encoded = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        let tmp = file.deletingLastPathComponent().appendingPathComponent(".launcher-settings.json.tmp")
        do {
            try encoded.write(to: tmp, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            if fm.fileExists(atPath: file.path) {
                _ = try fm.replaceItemAt(file, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: file)
            }
        } catch {
            try? fm.removeItem(at: tmp)
        }
    }

    func buildLaunchEnvironment(home: URL, runtimeDir: URL) -> [String: String] {
        // Start from a clean macOS baseline rather than inheriting LaunchServices/AppKit keys
        // (especially XPC_SERVICE_NAME and __CFBundleIdentifier from Bedrock Native.app, which
        // break WindowServer/GameController input routing in the spawned Catalyst process).
        let inherited = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": inherited["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin",
            "XPC_SERVICE_NAME": "0",
            "XPC_FLAGS": "0x0"
        ]
        for key in ["USER", "LOGNAME", "SHELL", "LANG", "LC_ALL", "LC_CTYPE", "SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING"] {
            if let val = inherited[key] {
                env[key] = val
            }
        }

        let fw = LauncherPaths.iosSupportFrameworks
        let lib = LauncherPaths.iosSupportLibraries

        env["DYLD_INSERT_LIBRARIES"] = runtimeDir.appendingPathComponent("libPearRuntime.dylib").path
        env["DYLD_FRAMEWORK_PATH"] = fw
        env["DYLD_FALLBACK_FRAMEWORK_PATH"] = fw
        env["DYLD_LIBRARY_PATH"] = lib
        env["DYLD_FALLBACK_LIBRARY_PATH"] = "\(lib):\(runtimeDir.path)"

        env["HOME"] = home.path
        env["CFFIXED_USER_HOME"] = home.path
        env["TMPDIR"] = home.appendingPathComponent("tmp").path + "/"

        env["PEAR_HOME_DIR"] = home.path
        env["PEAR_SUPPORT_ROOT"] = home.appendingPathComponent("keychain").path
        env["PEAR_KEYCHAIN_DIR"] = home.appendingPathComponent("keychain").path
        env["PEAR_LOG_FILE"] = home.appendingPathComponent("pearruntime.log").path

        env["PEAR_ALLOW_POINTER_LOCK"] = "1"
        env["PEAR_NO_BACKGROUND_EXIT"] = "1"
        env["PEAR_KEEP_TITLEBAR_OVERLAP"] = "1"
        if controllerCompat {
            env["PEAR_CONTROLLER_COMPAT"] = "1"
            env["PEAR_CONTROLLER_REPLAY"] = "1"
        }

        env["BOM_VSYNC"] = vsync ? "on" : "off"
        env["BOM_FRAME_LIMIT"] = String(frameLimit)
        env["BOM_NATIVE_SCALE"] = nativeScale ? "1" : "0"
        env["BOM_ENGINE_RESIZE"] = engineResize ? "1" : "0"
        env["BOM_RESIZE_RECOVERY"] = resizeRecovery ? "1" : "0"
        env["BOM_POINTER_LOCK"] = pointerLock ? "1" : "0"
        env["BOM_FULLSCREEN_GRAB"] = fullscreenGrab ? "1" : "0"
        env["BOM_INVERT_SCROLL"] = invertScroll ? "1" : "0"
        env["BOM_QUIET_KEYS"] = quietKeys ? "1" : "0"
        env["BOM_SYSTEM_POINTER"] = systemPointer ? "1" : "0"
        env["BOM_KEEP_ACTIVE"] = keepActive ? "1" : "0"
        env["BOM_CLEAN_EXIT"] = cleanExit ? "1" : "0"
        if diagnostics {
            env["BOM_DIAGNOSTICS"] = "1"
        }

        // Custom user KEY=VALUE overrides
        for rawLine in customEnvText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                env[key] = val
            }
        }
        return env
    }

    var activeShimCount: Int {
        [nativeScale, engineResize, resizeRecovery, pointerLock, quietKeys, systemPointer, cleanExit, true].filter { $0 }.count
    }

    var framePacingSummary: String {
        let vs = vsync ? "VSync On" : "VSync Off"
        let cap = frameLimit > 0 ? "\(frameLimit) FPS" : "Uncapped"
        return "\(vs) · \(cap)"
    }
}
