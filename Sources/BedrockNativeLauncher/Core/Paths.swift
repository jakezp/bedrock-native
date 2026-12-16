import Foundation

enum LauncherPaths {
    static let homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser

    static let dataRoot: URL = homeDirectory
        .appendingPathComponent("Library/Application Support/BedrockOnMacOS", isDirectory: true)

    static let iosRoot: URL = dataRoot.appendingPathComponent("ios", isDirectory: true)
    static let ipasDir: URL = iosRoot.appendingPathComponent("ipas", isDirectory: true)
    static let appsDir: URL = iosRoot.appendingPathComponent("apps", isDirectory: true)
    static let homesDir: URL = iosRoot.appendingPathComponent("homes", isDirectory: true)
    static let runtimeBaseDir: URL = iosRoot.appendingPathComponent("runtime", isDirectory: true)
    static let stagingDir: URL = iosRoot.appendingPathComponent("staging", isDirectory: true)
    static let settingsFile: URL = dataRoot.appendingPathComponent("launcher-settings.json", isDirectory: false)

    static let pinnedRuntimeCommitPrefix = "f25e65e12f83"
    static let iosSupportFrameworks = "/System/iOSSupport/System/Library/Frameworks"
    static let iosSupportLibraries = "/System/iOSSupport/usr/lib"

    static let ipswAuthFile: URL = homeDirectory
        .appendingPathComponent(".config/ipsw/fairplay/authorization.fpauth", isDirectory: false)
    static let ipswPreparedDir: URL = homeDirectory
        .appendingPathComponent(".config/ipsw/fairplay/prepared", isDirectory: true)
    static let ipswPreparedStateFile: URL = ipswPreparedDir
        .appendingPathComponent("state.bin", isDirectory: false)

    static func resolveRuntimeDir() -> URL? {
        let fm = FileManager.default
        let pinned = runtimeBaseDir.appendingPathComponent(pinnedRuntimeCommitPrefix, isDirectory: true)
        if fm.fileExists(atPath: pinned.appendingPathComponent("libPearRuntime.dylib").path) {
            return pinned
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("pearruntime", isDirectory: true),
           fm.fileExists(atPath: bundled.appendingPathComponent("libPearRuntime.dylib").path) {
            return bundled
        }
        if let entries = try? fm.contentsOfDirectory(at: runtimeBaseDir, includingPropertiesForKeys: nil) {
            for entry in entries.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                if fm.fileExists(atPath: entry.appendingPathComponent("libPearRuntime.dylib").path) {
                    return entry
                }
            }
        }
        return nil
    }

    static func profileHome(_ profile: String) -> URL {
        homesDir.appendingPathComponent(profile, isDirectory: true)
    }

    static func pidFile(for profile: String) -> URL {
        profileHome(profile).appendingPathComponent("game.pid", isDirectory: false)
    }

    static func launchLog(for profile: String) -> URL {
        profileHome(profile).appendingPathComponent("launch.log", isDirectory: false)
    }

    static func runtimeLog(for profile: String) -> URL {
        profileHome(profile).appendingPathComponent("pearruntime.log", isDirectory: false)
    }

    static func worldsDir(for profile: String) -> URL {
        profileHome(profile)
            .appendingPathComponent("Documents/games/com.mojang/minecraftWorlds", isDirectory: true)
    }

    static func mojangDataDir(for profile: String) -> URL {
        profileHome(profile)
            .appendingPathComponent("Documents/games/com.mojang", isDirectory: true)
    }

    static func externalServersFile(for profile: String) -> URL {
        mojangDataDir(for: profile)
            .appendingPathComponent("minecraftpe/external_servers.txt", isDirectory: false)
    }

    static func ensureProfileDirectories(for profile: String) throws {
        let fm = FileManager.default
        let home = profileHome(profile)
        for sub in ["Documents", "Library/Preferences", "Library/Caches", "tmp", "keychain"] {
            try fm.createDirectory(at: home.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }
}
