import Foundation

struct GameProfile: Identifiable, Equatable, Sendable {
    let name: String
    let homeURL: URL
    let worldCount: Int
    let sizeBytes: Int64

    var id: String { name }

    var displayName: String {
        name == "poc" ? "Default (poc)" : name
    }
}

struct MinecraftWorld: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let folderURL: URL
    let iconURL: URL?
    let sizeBytes: Int64
    let lastModified: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct ProfileAndWorldsManager: Sendable {
    func listProfiles() -> [GameProfile] {
        let fm = FileManager.default
        let base = LauncherPaths.homesDir
        var names: Set<String> = ["poc"]
        if let entries = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for entry in entries {
                if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    names.insert(entry.lastPathComponent)
                }
            }
        }

        return names.sorted { a, b in
            if a == "poc" { return true }
            if b == "poc" { return false }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }.map { name in
            let home = LauncherPaths.profileHome(name)
            let worlds = listWorlds(for: name)
            let size = BuildManager.directorySize(home.appendingPathComponent("Documents"))
            return GameProfile(name: name, homeURL: home, worldCount: worlds.count, sizeBytes: size)
        }
    }

    func createProfile(named rawName: String) throws -> String {
        let cleaned = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !cleaned.isEmpty else {
            throw NSError(domain: "BedrockNativeLauncher", code: 1, userInfo: [NSLocalizedDescriptionKey: "Profile name must contain letters or numbers."])
        }
        try LauncherPaths.ensureProfileDirectories(for: cleaned)
        return cleaned
    }

    func listWorlds(for profile: String) -> [MinecraftWorld] {
        let fm = FileManager.default
        let dir = LauncherPaths.worldsDir(for: profile)
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var worlds: [MinecraftWorld] = []
        for folder in entries {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let nameFile = folder.appendingPathComponent("levelname.txt")
            let rawName = (try? String(contentsOf: nameFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let worldName = (rawName?.isEmpty == false) ? rawName! : folder.lastPathComponent

            let icon = folder.appendingPathComponent("world_icon.jpeg")
            let iconURL = fm.fileExists(atPath: icon.path) ? icon : nil

            let levelDat = folder.appendingPathComponent("level.dat")
            let modDate = (try? levelDat.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? Date.distantPast

            let size = BuildManager.directorySize(folder)
            worlds.append(MinecraftWorld(
                id: folder.lastPathComponent,
                name: worldName,
                folderURL: folder,
                iconURL: iconURL,
                sizeBytes: size,
                lastModified: modDate
            ))
        }
        return worlds.sorted { $0.lastModified > $1.lastModified }
    }

    func exportWorld(_ world: MinecraftWorld, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", world.folderURL.path, destination.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(domain: "BedrockNativeLauncher", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to package .mcworld archive."])
        }
    }
}
