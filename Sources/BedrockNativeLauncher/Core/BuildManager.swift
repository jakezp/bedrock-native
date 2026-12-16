import CryptoKit
import Darwin
import Foundation

struct InstalledBuild: Identifiable, Equatable, Sendable {
    let version: String
    let buildNumber: String
    let minimumOS: String
    let sha256: String
    let ipaURL: URL
    let preparedAppURL: URL?
    let isPreparedUpToDate: Bool
    let binaryCount: Int
    let ipaSizeBytes: Int64
    let appSizeBytes: Int64
    let addedAt: Date?

    var id: String { version }

    var totalSizeMB: Double {
        Double(ipaSizeBytes + appSizeBytes) / 1_048_576.0
    }
}

struct RuntimeInfo: Equatable, Sendable {
    let directory: URL
    let version: String
    let commit: String
    let sdk: String
    let modules: [String]
    let dylibSizeKB: Int
}

struct IpswStatus: Equatable, Sendable {
    let binaryPath: String?
    let version: String?
    let authorized: Bool
    let signedIn: Bool

    var isReadyToAcquire: Bool {
        binaryPath != nil && authorized && signedIn
    }
}

struct BuildProgress: Equatable, Sendable {
    let stage: String
    let detail: String
    let fraction: Double? // nil = indeterminate
}

enum BuildError: LocalizedError {
    case commandFailed(String, String)
    case invalidIPA(String)
    case encryptedBinaries([String])
    case ipswNotReady(String)
    case gameRunning

    var errorDescription: String? {
        switch self {
        case .commandFailed(let cmd, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "\(cmd) failed." : "\(cmd) failed: \(trimmed)"
        case .invalidIPA(let msg):
            return msg
        case .encryptedBinaries(let list):
            return "This IPA still has encrypted binaries (\(list.joined(separator: ", "))). Decrypt it first."
        case .ipswNotReady(let msg):
            return msg
        case .gameRunning:
            return "Stop Minecraft before modifying builds."
        }
    }
}

struct BuildManager: Sendable {
    static let bundleID = "com.mojang.minecraftpe"
    static let catalystMinVersion = "15.0"

    func listBuilds() -> [InstalledBuild] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: LauncherPaths.ipasDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [InstalledBuild] = []
        for folder in entries {
            let version = folder.lastPathComponent
            let ipaURL = folder.appendingPathComponent("Minecraft.ipa")
            let receiptURL = folder.appendingPathComponent("receipt.json")
            guard fm.fileExists(atPath: ipaURL.path),
                  let receiptData = try? Data(contentsOf: receiptURL),
                  let receipt = (try? JSONSerialization.jsonObject(with: receiptData)) as? [String: Any] else {
                continue
            }

            let sha = (receipt["sha256"] as? String) ?? ""
            let buildNum = (receipt["build"] as? String) ?? version
            let minOS = (receipt["minimumOS"] as? String) ?? "14.0"
            let binCount = (receipt["binaries"] as? Int) ?? 0
            let addedTS = (receipt["added"] as? TimeInterval)
            let ipaSize = Self.fileSize(ipaURL)

            let appFolder = LauncherPaths.appsDir.appendingPathComponent(version, isDirectory: true)
            let preparedJSON = appFolder.appendingPathComponent("prepared.json")
            let bundleRel = (receipt["bundle"] as? String) ?? "Payload/minecraftpe.app"
            let appBundle = appFolder.appendingPathComponent(bundleRel, isDirectory: true)
            var preparedUpToDate = false
            if fm.fileExists(atPath: appBundle.path),
               let pData = try? Data(contentsOf: preparedJSON),
               let pDict = (try? JSONSerialization.jsonObject(with: pData)) as? [String: Any],
               let pSHA = pDict["ipaSHA256"] as? String {
                preparedUpToDate = !sha.isEmpty && pSHA == sha
            }

            let appSize = fm.fileExists(atPath: appFolder.path) ? Self.directorySize(appFolder) : 0

            results.append(InstalledBuild(
                version: version,
                buildNumber: buildNum,
                minimumOS: minOS,
                sha256: sha,
                ipaURL: ipaURL,
                preparedAppURL: fm.fileExists(atPath: appBundle.path) ? appBundle : nil,
                isPreparedUpToDate: preparedUpToDate,
                binaryCount: binCount,
                ipaSizeBytes: ipaSize,
                appSizeBytes: appSize,
                addedAt: addedTS.map { Date(timeIntervalSince1970: $0) }
            ))
        }

        return results.sorted { lhs, rhs in
            Self.compareVersions(lhs.version, rhs.version) == .orderedDescending
        }
    }

    func inspectRuntime() -> RuntimeInfo? {
        guard let dir = LauncherPaths.resolveRuntimeDir() else { return nil }
        let dylib = dir.appendingPathComponent("libPearRuntime.dylib")
        let sizeKB = Int(Self.fileSize(dylib) / 1024)
        let buildJSON = dir.appendingPathComponent("build.json")
        if let data = try? Data(contentsOf: buildJSON),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return RuntimeInfo(
                directory: dir,
                version: (dict["version"] as? String) ?? "0.10.1+blockintosh",
                commit: String(((dict["commit"] as? String) ?? dir.lastPathComponent).prefix(12)),
                sdk: ((dict["sdk"] as? String) as NSString?)?.lastPathComponent ?? "MacOSX SDK",
                modules: (dict["modules"] as? [String]) ?? [],
                dylibSizeKB: sizeKB
            )
        }
        return RuntimeInfo(
            directory: dir,
            version: "PearRuntime",
            commit: dir.lastPathComponent,
            sdk: "MacOSX SDK",
            modules: [],
            dylibSizeKB: sizeKB
        )
    }

    func inspectIpswStatus() -> IpswStatus {
        let fm = FileManager.default
        let candidates = ["/opt/homebrew/bin/ipsw", "/usr/local/bin/ipsw"]
        let binary = candidates.first { fm.isExecutableFile(atPath: $0) }
        var version: String?
        if let binary {
            if let out = try? Self.runCapture(executable: binary, arguments: ["version"]),
               let match = out.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                version = String(out[match])
            }
        }
        let authorized = fm.fileExists(atPath: LauncherPaths.ipswAuthFile.path)
        var signedIn = false
        if fm.fileExists(atPath: LauncherPaths.ipswPreparedDir.path) {
            let status = Self.runExitCode(
                executable: "/usr/bin/security",
                arguments: ["find-generic-password", "-s", "ipsw-auth.service"]
            )
            signedIn = (status == 0)
        }
        return IpswStatus(binaryPath: binary, version: version, authorized: authorized, signedIn: signedIn)
    }

    // MARK: - Pure Swift Import & Prepare

    func importAndPrepareIPA(
        from sourceURL: URL,
        onProgress: @escaping @Sendable (BuildProgress) -> Void
    ) throws -> InstalledBuild {
        let fm = FileManager.default
        try fm.createDirectory(at: LauncherPaths.stagingDir, withIntermediateDirectories: true)
        let staging = LauncherPaths.stagingDir.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        onProgress(BuildProgress(stage: "Inspecting IPA", detail: sourceURL.lastPathComponent, fraction: 0.12))

        let unpackDir = staging.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
        try Self.runChecked(executable: "/usr/bin/ditto", arguments: ["-x", "-k", "--noacl", sourceURL.path, unpackDir.path])

        let payloadDir = unpackDir.appendingPathComponent("Payload", isDirectory: true)
        let appBundles = ((try? fm.contentsOfDirectory(at: payloadDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }
        guard appBundles.count == 1, let bundle = appBundles.first else {
            throw BuildError.invalidIPA("The IPA must contain exactly one .app bundle under Payload/.")
        }

        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = (try? PropertyListSerialization.propertyList(from: infoData, format: nil)) as? [String: Any] else {
            throw BuildError.invalidIPA("Could not read Info.plist inside \(bundle.lastPathComponent).")
        }
        guard (info["CFBundleIdentifier"] as? String) == Self.bundleID else {
            throw BuildError.invalidIPA("Not Minecraft for iOS (bundle ID is \(info["CFBundleIdentifier"] ?? "unknown")).")
        }
        guard let version = info["CFBundleShortVersionString"] as? String,
              version.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil else {
            throw BuildError.invalidIPA("Invalid Minecraft version string in Info.plist.")
        }
        let buildNumber = (info["CFBundleVersion"] as? String) ?? version
        let executable = (info["CFBundleExecutable"] as? String) ?? "minecraftpe"
        let minOS = (info["MinimumOSVersion"] as? String) ?? "14.0"

        onProgress(BuildProgress(stage: "Verifying Binaries", detail: "Checking arm64 & encryption flags…", fraction: 0.30))

        let machos = Self.findMachOFiles(in: bundle)
        var encrypted: [String] = []
        for bin in machos {
            if Self.isMachOEncrypted(bin) {
                encrypted.append(bin.lastPathComponent)
            }
        }
        if !encrypted.isEmpty {
            throw BuildError.encryptedBinaries(encrypted)
        }

        onProgress(BuildProgress(stage: "Storing IPA", detail: "Hashing & saving Minecraft \(version)…", fraction: 0.48))

        let sha = try Self.sha256Hex(of: sourceURL)
        try fm.createDirectory(at: LauncherPaths.ipasDir, withIntermediateDirectories: true)
        let freshIPAFolder = LauncherPaths.ipasDir.appendingPathComponent(".\(version)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: freshIPAFolder, withIntermediateDirectories: true)
        let storedIPA = freshIPAFolder.appendingPathComponent("Minecraft.ipa")
        try fm.copyItem(at: sourceURL, to: storedIPA)

        let receipt: [String: Any] = [
            "bundle": "Payload/\(bundle.lastPathComponent)",
            "bundleID": Self.bundleID,
            "version": version,
            "build": buildNumber,
            "executable": executable,
            "minimumOS": minOS,
            "architecture": "arm64",
            "encrypted": false,
            "binaries": machos.count,
            "encryptedBinaries": [String](),
            "licensed": fm.fileExists(atPath: bundle.appendingPathComponent("SC_Info").path),
            "sha256": sha,
            "source": ["kind": "swift-launcher-import"],
            "added": Int(Date().timeIntervalSince1970)
        ]
        let receiptData = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
        try receiptData.write(to: freshIPAFolder.appendingPathComponent("receipt.json"))

        let finalIPAFolder = LauncherPaths.ipasDir.appendingPathComponent(version, isDirectory: true)
        try Self.atomicReplaceDirectory(target: finalIPAFolder, replacement: freshIPAFolder)

        // Prepare Catalyst bundle directly from the unpacked copy
        try prepareUnpackedBundle(
            unpackedRoot: unpackDir,
            bundle: bundle,
            version: version,
            buildNumber: buildNumber,
            executable: executable,
            minOS: minOS,
            ipaSHA: sha,
            onProgress: onProgress
        )

        guard let installed = listBuilds().first(where: { $0.version == version }) else {
            throw BuildError.invalidIPA("Build \(version) was imported but could not be reloaded.")
        }
        return installed
    }

    func prepareExistingBuild(
        version: String,
        onProgress: @escaping @Sendable (BuildProgress) -> Void
    ) throws -> URL {
        guard let build = listBuilds().first(where: { $0.version == version }) else {
            throw BuildError.invalidIPA("Minecraft \(version) IPA is not installed.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: LauncherPaths.stagingDir, withIntermediateDirectories: true)
        let staging = LauncherPaths.stagingDir.appendingPathComponent("prepare-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        onProgress(BuildProgress(stage: "Unpacking IPA", detail: "Minecraft \(version)…", fraction: 0.15))
        try Self.runChecked(executable: "/usr/bin/ditto", arguments: ["-x", "-k", "--noacl", build.ipaURL.path, staging.path])

        let bundle = staging.appendingPathComponent("Payload/minecraftpe.app", isDirectory: true)
        guard fm.fileExists(atPath: bundle.path) else {
            throw BuildError.invalidIPA("Payload/minecraftpe.app not found in IPA.")
        }
        try prepareUnpackedBundle(
            unpackedRoot: staging,
            bundle: bundle,
            version: build.version,
            buildNumber: build.buildNumber,
            executable: "minecraftpe",
            minOS: build.minimumOS,
            ipaSHA: build.sha256,
            onProgress: onProgress
        )
        return LauncherPaths.appsDir
            .appendingPathComponent(version, isDirectory: true)
            .appendingPathComponent("Payload/minecraftpe.app", isDirectory: true)
    }

    /// Download, decrypt, inspect, store, and prepare the latest Minecraft directly via `ipsw` (no Python).
    func acquireFromAppStore(
        onProgress: @escaping @Sendable (BuildProgress) -> Void
    ) throws -> InstalledBuild {
        let setup = SetupManager().inspectStatus()
        guard setup.cltInstalled else {
            throw BuildError.ipswNotReady("Xcode Command Line Tools are not installed. Open the Setup Wizard to install them.")
        }
        guard let ipsw = setup.ipswPath, setup.ipswFromBlacktopTap else {
            throw BuildError.ipswNotReady("blacktop/tap/ipsw is not installed. Open the Setup Wizard to install it.")
        }
        guard setup.macPrepared else {
            throw BuildError.ipswNotReady("This Mac hasn't been prepared for App Store downloads yet. Open the Setup Wizard and run Step 4.")
        }
        guard setup.fairplayAuthorized else {
            throw BuildError.ipswNotReady("Local FairPlay authorization is missing. Open the Setup Wizard and run Step 5.")
        }
        guard setup.appleSignedIn else {
            throw BuildError.ipswNotReady("Not signed in to an Apple Account. Open the Setup Wizard and run Step 6.")
        }

        let fm = FileManager.default
        try fm.createDirectory(at: LauncherPaths.stagingDir, withIntermediateDirectories: true)
        let staging = LauncherPaths.stagingDir.appendingPathComponent("acquire-\(UUID().uuidString)", isDirectory: true)
        let downloads = staging.appendingPathComponent("download", isDirectory: true)
        let decrypted = staging.appendingPathComponent("decrypted", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        try fm.createDirectory(at: decrypted, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        onProgress(BuildProgress(stage: "Downloading from App Store", detail: "Connecting to Apple App Store…", fraction: 0.05))
        do {
            // Note: Omit --store-front so ipsw 3.1.759+ uses the modern FairPlay downloader configured by
            // `ipsw download ipa setup` + `ipsw download ipa signin` rather than the legacy downloader.
            try Self.runIpswWithProgress(
                executable: ipsw,
                arguments: ["download", "ipa", "--output", downloads.path, Self.bundleID]
            ) { pct, detail in
                onProgress(BuildProgress(stage: "Downloading from App Store", detail: detail, fraction: 0.05 + pct * 0.45))
            }
        } catch BuildError.commandFailed(_, let raw) {
            throw BuildError.ipswNotReady(Self.explainIpswError(stage: "download", rawOutput: raw))
        }

        let ipas = ((try? fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "ipa" }
        guard let downloadedIPA = ipas.first else {
            throw BuildError.invalidIPA("ipsw finished downloading but no .ipa file was found.")
        }

        onProgress(BuildProgress(stage: "Decrypting FairPlay IPA", detail: downloadedIPA.lastPathComponent, fraction: 0.55))
        do {
            try Self.runChecked(
                executable: ipsw,
                arguments: ["macho", "decrypt-ipa", downloadedIPA.path, "--output", decrypted.path],
                extraEnv: ["NO_COLOR": "1"]
            )
        } catch BuildError.commandFailed(_, let raw) {
            throw BuildError.ipswNotReady(Self.explainIpswError(stage: "decrypt", rawOutput: raw))
        }

        let repacked = decrypted.appendingPathComponent("repacked.ipa")
        guard fm.fileExists(atPath: repacked.path) else {
            throw BuildError.invalidIPA("ipsw decrypt-ipa did not produce repacked.ipa.")
        }

        return try importAndPrepareIPA(from: repacked) { sub in
            let scaled = 0.65 + (sub.fraction ?? 0.5) * 0.35
            onProgress(BuildProgress(stage: sub.stage, detail: sub.detail, fraction: scaled))
        }
    }

    private static func explainIpswError(stage: String, rawOutput: String) -> String {
        let lower = PTYRunner.stripANSI(rawOutput).lowercased()
        if stage == "download" {
            if lower.contains("paid apps cannot be purchased") || (lower.contains("license") && lower.contains("not found")) {
                return "This Apple Account doesn't own Minecraft for iOS. Sign in with the Apple Account that purchased Minecraft on the iOS App Store."
            }
            if lower.contains("sign in") || lower.contains("signin") || lower.contains("verification code")
                || lower.contains("two-factor") || lower.contains("2fa") || lower.contains("too old")
                || lower.contains("credentials") || lower.contains("not a terminal") {
                return "Your Apple Account session expired or requires verification. Open the Setup Wizard and re-run Step 6 (Sign In)."
            }
        } else {
            if lower.contains("platform or input format is not supported") {
                return "Your installed ipsw doesn't support FairPlay decryption. Open the Setup Wizard and run Step 3 to install blacktop/tap/ipsw."
            }
            if lower.contains("authorization") || lower.contains("license record") {
                return "Local FairPlay authorization doesn't match this download. Sign in to the Mac App Store with the same Apple Account, download any iPhone/iPad app once, and re-run Step 5 in the Setup Wizard."
            }
        }
        let cleaned = PTYRunner.stripANSI(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "ipsw \(stage) failed." : cleaned
    }

    func deleteBuild(version: String) throws -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for folder in [
            LauncherPaths.ipasDir.appendingPathComponent(version, isDirectory: true),
            LauncherPaths.appsDir.appendingPathComponent(version, isDirectory: true)
        ] where fm.fileExists(atPath: folder.path) {
            freed += Self.directorySize(folder)
            try fm.removeItem(at: folder)
        }
        return freed
    }

    // MARK: - Internal Catalyst Conversion

    private func prepareUnpackedBundle(
        unpackedRoot: URL,
        bundle: URL,
        version: String,
        buildNumber: String,
        executable: String,
        minOS: String,
        ipaSHA: String,
        onProgress: @escaping @Sendable (BuildProgress) -> Void
    ) throws {
        let fm = FileManager.default
        for leftover in ["SC_Info", "_CodeSignature", "embedded.mobileprovision"] {
            let item = bundle.appendingPathComponent(leftover)
            if fm.fileExists(atPath: item.path) {
                try? fm.removeItem(at: item)
            }
        }

        let machos = Self.findMachOFiles(in: bundle)
        var rewrittenMap: [String: String] = [:]
        for (idx, binary) in machos.enumerated() {
            let rel = binary.path.replacingOccurrences(of: bundle.path + "/", with: "")
            let frac = 0.58 + (Double(idx) / Double(max(machos.count, 1))) * 0.22
            onProgress(BuildProgress(stage: "Converting to Mac Catalyst", detail: binary.lastPathComponent, fraction: frac))
            let sdk = try Self.rewriteToCatalyst(binary: binary)
            rewrittenMap[rel] = sdk
        }

        onProgress(BuildProgress(stage: "Patching Info.plist & Signing", detail: "Ad-hoc Catalyst signature…", fraction: 0.86))
        try Self.patchInfoPlist(bundle: bundle)

        let frameworksDir = bundle.appendingPathComponent("Frameworks", isDirectory: true)
        if let nested = try? fm.contentsOfDirectory(at: frameworksDir, includingPropertiesForKeys: nil) {
            for item in nested where item.pathExtension == "framework" || item.pathExtension == "dylib" {
                try Self.runChecked(executable: "/usr/bin/codesign", arguments: ["--force", "--sign", "-", "--timestamp=none", item.path])
            }
        }
        try Self.runChecked(executable: "/usr/bin/codesign", arguments: ["--force", "--sign", "-", "--timestamp=none", bundle.path])
        try Self.runChecked(executable: "/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", bundle.path])

        let preparedMeta: [String: Any] = [
            "bundle": "Payload/\(bundle.lastPathComponent)",
            "bundleID": Self.bundleID,
            "version": version,
            "build": buildNumber,
            "executable": executable,
            "minimumOS": minOS,
            "architecture": "arm64",
            "encrypted": false,
            "binaries": rewrittenMap,
            "encryptedBinaries": [String](),
            "licensed": true,
            "ipaSHA256": ipaSHA,
            "prepared": Int(Date().timeIntervalSince1970)
        ]
        let metaData = try JSONSerialization.data(withJSONObject: preparedMeta, options: [.prettyPrinted, .sortedKeys])

        try fm.createDirectory(at: LauncherPaths.appsDir, withIntermediateDirectories: true)
        let freshAppDir = LauncherPaths.appsDir.appendingPathComponent(".prepare-\(version)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: freshAppDir.appendingPathComponent("Payload", isDirectory: true), withIntermediateDirectories: true)
        try fm.moveItem(at: bundle, to: freshAppDir.appendingPathComponent("Payload/\(bundle.lastPathComponent)", isDirectory: true))
        try metaData.write(to: freshAppDir.appendingPathComponent("prepared.json"))

        let targetAppDir = LauncherPaths.appsDir.appendingPathComponent(version, isDirectory: true)
        try Self.atomicReplaceDirectory(target: targetAppDir, replacement: freshAppDir)

        onProgress(BuildProgress(stage: "Ready", detail: "Minecraft \(version) prepared for Metal", fraction: 1.0))
    }

    private static func rewriteToCatalyst(binary: URL) throws -> String {
        let shown = (try? runCapture(executable: "/usr/bin/xcrun", arguments: ["vtool", "-show-build", binary.path])) ?? ""
        var sdk = "18.0"
        if let range = shown.range(of: #"\bsdk\s+(\d+(?:\.\d+)*)"#, options: .regularExpression) {
            let token = String(shown[range]).replacingOccurrences(of: "sdk", with: "").trimmingCharacters(in: .whitespaces)
            if token != "n/a", !token.isEmpty {
                sdk = token
            }
        }
        _ = runExitCode(executable: "/usr/bin/codesign", arguments: ["--remove-signature", binary.path])
        let tmpOut = binary.deletingLastPathComponent().appendingPathComponent(binary.lastPathComponent + ".catalyst")
        try runChecked(executable: "/usr/bin/xcrun", arguments: [
            "vtool", "-set-build-version", "maccatalyst", catalystMinVersion, sdk, "-replace",
            "-output", tmpOut.path, binary.path
        ])
        // Use atomic POSIX rename (not FileManager.replaceItemAt, which copies the old file's 0644 mode back!)
        // and explicitly restore 0755 after replacing so ipsw's repacked IPA binaries are always executable.
        if Darwin.rename(tmpOut.path, binary.path) != 0 {
            try FileManager.default.removeItem(at: binary)
            try FileManager.default.moveItem(at: tmpOut, to: binary)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return sdk
    }

    private static func patchInfoPlist(bundle: URL) throws {
        let path = bundle.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: path)
        guard var info = (try PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            throw BuildError.invalidIPA("Could not parse Info.plist for Catalyst patching.")
        }
        info["CFBundleSupportedPlatforms"] = ["MacOSX"]
        info["DTPlatformName"] = "macosx"
        info["LSMinimumSystemVersion"] = "15.0"
        info.removeValue(forKey: "UIRequiredDeviceCapabilities")
        if info["GCSupportsControllerUserInteraction"] == nil {
            info["GCSupportsControllerUserInteraction"] = true
        }
        if info["GCSupportedGameControllers"] == nil {
            info["GCSupportedGameControllers"] = [
                ["ProfileName": "ExtendedGamepad"],
                ["ProfileName": "MicroGamepad"]
            ]
        }
        info["LSApplicationCategoryType"] = "public.app-category.games"
        info["GCSupportsGameMode"] = true
        let updated = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try updated.write(to: path, options: .atomic)
    }

    // MARK: - Mach-O Inspection (Native Swift)

    private static func findMachOFiles(in bundle: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: bundle, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            return []
        }
        var found: [URL] = []
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  vals.isSymbolicLink != true,
                  (vals.fileSize ?? 0) >= 4096 else {
                continue
            }
            guard let fh = try? FileHandle(forReadingFrom: url),
                  let magic = try? fh.read(upToCount: 4),
                  magic.count == 4 else {
                continue
            }
            try? fh.close()
            let le = magic.withUnsafeBytes { $0.load(as: UInt32.self) }
            let be = UInt32(bigEndian: le)
            if le == 0xFEEDFACF || be == 0xCAFEBABE || be == 0xCAFEBABF {
                found.append(url)
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    private static func isMachOEncrypted(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 32), header.count >= 24 else { return false }
        let magic = header.withUnsafeBytes { $0.load(as: UInt32.self) }
        guard magic == 0xFEEDFACF else { return false }
        let ncmds = header.withUnsafeBytes { $0.load(fromByteOffset: 16, as: UInt32.self) }
        let sizeofcmds = header.withUnsafeBytes { $0.load(fromByteOffset: 20, as: UInt32.self) }
        guard sizeofcmds < 16 * 1024 * 1024,
              let cmds = try? fh.read(upToCount: Int(sizeofcmds)),
              cmds.count >= Int(sizeofcmds) else {
            return false
        }
        var offset = 0
        for _ in 0..<ncmds {
            guard offset + 8 <= cmds.count else { break }
            let cmd = cmds.withUnsafeBytes { $0.load(fromByteOffset: offset, as: UInt32.self) }
            let cmdSize = Int(cmds.withUnsafeBytes { $0.load(fromByteOffset: offset + 4, as: UInt32.self) })
            guard cmdSize >= 8, offset + cmdSize <= cmds.count else { break }
            // LC_ENCRYPTION_INFO_64 = 0x2C
            if cmd == 0x2C && cmdSize >= 20 {
                let cryptid = cmds.withUnsafeBytes { $0.load(fromByteOffset: offset + 16, as: UInt32.self) }
                if cryptid != 0 { return true }
            }
            offset += cmdSize
        }
        return false
    }

    // MARK: - Helpers

    private static func atomicReplaceDirectory(target: URL, replacement: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            let old = target.deletingLastPathComponent()
                .appendingPathComponent(".old-\(target.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: target, to: old)
            try fm.moveItem(at: replacement, to: target)
            try? fm.removeItem(at: old)
        } else {
            try fm.moveItem(at: replacement, to: target)
        }
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = (try? fh.read(upToCount: 1 << 20)) ?? Data()
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func runChecked(executable: String, arguments: [String], extraEnv: [String: String] = [:]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if !extraEnv.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnv { env[k] = v }
            process.environment = env
        }
        let errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        try process.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let msg = String(decoding: errData, as: UTF8.self)
            throw BuildError.commandFailed((executable as NSString).lastPathComponent, msg)
        }
    }

    private static func runIpswWithProgress(
        executable: String,
        arguments: [String],
        onPercent: @escaping @Sendable (Double, String) -> Void
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("IPSW_") }
        env["NO_COLOR"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe

        try process.run()

        let fh = pipe.fileHandleForReading
        var allOutput = ""
        let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)%"#)
        while true {
            let chunk = fh.availableData
            if chunk.isEmpty { break }
            let text = String(decoding: chunk, as: UTF8.self)
            allOutput += text
            for line in text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
                let clean = line.trimmingCharacters(in: .whitespaces)
                if let regex, let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
                   let r = Range(match.range(at: 1), in: clean),
                   let pct = Double(clean[r]) {
                    onPercent(min(max(pct / 100.0, 0), 1), clean)
                }
            }
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw BuildError.commandFailed("ipsw", String(allOutput.suffix(600)))
        }
    }

    private static func runCapture(executable: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func runExitCode(executable: String, arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }

    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va < vb ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? Int64) ?? 0
    }

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in en {
            if let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               v.isRegularFile == true {
                total += Int64(v.fileSize ?? 0)
            }
        }
        return total
    }
}
