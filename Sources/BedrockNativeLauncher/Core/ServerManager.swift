import Darwin
import Foundation

struct ExternalServer: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var address: String
    var port: Int
    var lastPlayed: Int

    init(id: UUID = UUID(), name: String, address: String, port: Int = 19132, lastPlayed: Int = 0) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.lastPlayed = lastPlayed
    }

    var displayEndpoint: String {
        port == 19132 ? address : "\(address):\(port)"
    }
}

struct ServerPingResult: Equatable, Sendable {
    let online: Bool
    let latencyMs: Int?
    let motd: String?
    let version: String?
    let playersOnline: Int?
    let playersMax: Int?
    let gameMode: String?
}

struct ServerManager: Sendable {
    // RakNet Offline Message Data ID (16 magic bytes)
    private static let raknetMagic: [UInt8] = [
        0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
        0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78
    ]

    func loadServers(for profile: String) -> [ExternalServer] {
        let file = LauncherPaths.externalServersFile(for: profile)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            return []
        }

        var servers: [ExternalServer] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if let parsed = Self.parseLine(line) {
                servers.append(parsed)
            }
        }
        return servers
    }

    func saveServers(_ servers: [ExternalServer], for profile: String) throws {
        let file = LauncherPaths.externalServersFile(for: profile)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)

        var lines: [String] = []
        for (idx, server) in servers.enumerated() {
            let cleanName = Self.sanitizeField(server.name)
            let cleanAddr = server.address.trimmingCharacters(in: .whitespacesAndNewlines)
            let port = min(max(server.port, 1), 65535)
            let index = idx + 1
            // Bedrock format: "{}:{}:{}:{}:{}" or "{}:{}:[{}]:{}:{}" for IPv6
            if cleanAddr.contains(":") && !cleanAddr.hasPrefix("[") {
                lines.append("\(index):\(cleanName):[\(cleanAddr)]:\(port):\(server.lastPlayed)")
            } else {
                lines.append("\(index):\(cleanName):\(cleanAddr):\(port):\(server.lastPlayed)")
            }
        }

        let payload = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try payload.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Sends a standard Bedrock RakNet Unconnected Ping (0x01) and decodes Unconnected Pong (0x1C).
    func ping(address: String, port: Int, timeoutSeconds: Double = 2.0) -> ServerPingResult {
        let host = address
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty, port > 0, port <= 65535 else {
            return ServerPingResult(online: false, latencyMs: nil, motd: nil, version: nil, playersOnline: nil, playersMax: nil, gameMode: nil)
        }

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let first = res else {
            return ServerPingResult(online: false, latencyMs: nil, motd: nil, version: nil, playersOnline: nil, playersMax: nil, gameMode: nil)
        }
        defer { freeaddrinfo(res) }

        // Build 33-byte RakNet Unconnected Ping packet:
        // [0] = 0x01, [1..8] = timestamp (BE), [9..24] = magic, [25..32] = client GUID (BE)
        var packet = Data(capacity: 33)
        packet.append(0x01)
        var ts = UInt64(Date().timeIntervalSince1970 * 1000).bigEndian
        withUnsafeBytes(of: &ts) { packet.append(contentsOf: $0) }
        packet.append(contentsOf: Self.raknetMagic)
        var guid = UInt64.random(in: 1...UInt64.max).bigEndian
        withUnsafeBytes(of: &guid) { packet.append(contentsOf: $0) }

        var current: UnsafeMutablePointer<addrinfo>? = first
        while let addr = current {
            let sock = socket(addr.pointee.ai_family, addr.pointee.ai_socktype, addr.pointee.ai_protocol)
            if sock >= 0 {
                defer { close(sock) }
                var tv = timeval(
                    tv_sec: Int(timeoutSeconds),
                    tv_usec: Int32((timeoutSeconds - floor(timeoutSeconds)) * 1_000_000)
                )
                setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                let start = CFAbsoluteTimeGetCurrent()
                let sent = packet.withUnsafeBytes { raw -> ssize_t in
                    sendto(sock, raw.baseAddress, raw.count, 0, addr.pointee.ai_addr, addr.pointee.ai_addrlen)
                }
                if sent == packet.count {
                    var recvBuf = [UInt8](repeating: 0, count: 2048)
                    let n = recv(sock, &recvBuf, recvBuf.count, 0)
                    if n > 35 && recvBuf[0] == 0x1C {
                        let elapsedMs = max(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()), 1)
                        let strLen = Int(UInt16(recvBuf[33]) << 8 | UInt16(recvBuf[34]))
                        let payloadStart = 35
                        let payloadEnd = min(payloadStart + strLen, n)
                        let rawPong = String(decoding: recvBuf[payloadStart..<payloadEnd], as: UTF8.self)
                        return Self.decodePong(rawPong, latencyMs: elapsedMs)
                    }
                }
            }
            current = addr.pointee.ai_next
        }

        return ServerPingResult(online: false, latencyMs: nil, motd: nil, version: nil, playersOnline: nil, playersMax: nil, gameMode: nil)
    }

    // MARK: - Parsing Helpers

    private static func parseLine(_ line: String) -> ExternalServer? {
        // Handle IPv6 form: index:name:[addr]:port:timestamp
        if let openBracket = line.firstIndex(of: "["),
           let closeBracket = line.firstIndex(of: "]"),
           openBracket < closeBracket {
            let prefix = String(line[..<openBracket])
            let suffix = String(line[line.index(after: closeBracket)...])
            let addr = String(line[line.index(after: openBracket)..<closeBracket])
            // prefix is "index:name:"
            guard let firstColon = prefix.firstIndex(of: ":") else { return nil }
            var namePart = String(prefix[prefix.index(after: firstColon)...])
            if namePart.hasSuffix(":") { namePart.removeLast() }
            // suffix is ":port:timestamp"
            let suffixParts = suffix.split(separator: ":", omittingEmptySubsequences: false).filter { !$0.isEmpty }
            guard let portStr = suffixParts.first, let port = Int(portStr) else { return nil }
            let lastPlayed = suffixParts.count > 1 ? (Int(suffixParts[1]) ?? 0) : 0
            return ExternalServer(name: namePart, address: addr, port: port, lastPlayed: lastPlayed)
        }

        // Standard form: index:name:address:port:timestamp
        let parts = line.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let name = parts[1]
        let address = parts[2]
        let port = Int(parts[3]) ?? 19132
        let lastPlayed = parts.count >= 5 ? (Int(parts[4]) ?? 0) : 0
        guard !address.isEmpty else { return nil }
        return ExternalServer(name: name, address: address, port: port, lastPlayed: lastPlayed)
    }

    private static func sanitizeField(_ value: String) -> String {
        value
            .replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodePong(_ payload: String, latencyMs: Int) -> ServerPingResult {
        // Format: MCPE;MOTD;Protocol;Version;PlayersOnline;PlayersMax;ServerUID;SubMOTD;GameMode;...
        let fields = payload.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        let motd = fields.count > 1 ? stripMinecraftFormatting(fields[1]) : nil
        let version = fields.count > 3 ? fields[3] : nil
        let online = fields.count > 4 ? Int(fields[4]) : nil
        let maxP = fields.count > 5 ? Int(fields[5]) : nil
        let mode = fields.count > 8 ? fields[8] : nil
        return ServerPingResult(
            online: true,
            latencyMs: latencyMs,
            motd: motd?.isEmpty == true ? nil : motd,
            version: version?.isEmpty == true ? nil : version,
            playersOnline: online,
            playersMax: maxP,
            gameMode: mode?.isEmpty == true ? nil : mode
        )
    }

    private static func stripMinecraftFormatting(_ text: String) -> String {
        var out = ""
        var skipNext = false
        for ch in text {
            if skipNext {
                skipNext = false
                continue
            }
            if ch == "§" {
                skipNext = true
                continue
            }
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
