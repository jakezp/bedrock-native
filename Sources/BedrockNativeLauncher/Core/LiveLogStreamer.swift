import Foundation

enum LogSource: String, CaseIterable, Identifiable, Sendable {
    case game = "Game (launch.log)"
    case runtime = "PearRuntime (pearruntime.log)"

    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .game: return "Game Output"
        case .runtime: return "PearRuntime"
        }
    }
}

enum LogSeverity: Sendable {
    case normal
    case shim
    case warning
    case error
    case header
}

struct LogLine: Identifiable, Sendable {
    let id: Int
    let source: LogSource
    let text: String
    let severity: LogSeverity

    static func classify(_ text: String) -> LogSeverity {
        if text.hasPrefix("===") { return .header }
        let lower = text.lowercased()
        if lower.contains("[error]") || lower.contains("unknown exception") || lower.contains("fatal") || lower.contains("mutex lock failed") {
            return .error
        }
        if lower.contains("[warn]") || lower.contains("warning") || lower.contains("failed") {
            return .warning
        }
        if text.contains("[Blockintosh]") || text.contains("[PearRuntime]") {
            return .shim
        }
        return .normal
    }
}

@MainActor
final class LiveLogStreamer {
    private var gameOffset: UInt64 = 0
    private var runtimeOffset: UInt64 = 0
    private var nextID: Int = 1
    private let maxLines = 1500

    private(set) var gameLines: [LogLine] = []
    private(set) var runtimeLines: [LogLine] = []

    func reset() {
        gameOffset = 0
        runtimeOffset = 0
        gameLines.removeAll(keepingCapacity: true)
        runtimeLines.removeAll(keepingCapacity: true)
    }

    func poll(profile: String) -> Bool {
        let gChanged = readDelta(
            url: LauncherPaths.launchLog(for: profile),
            source: .game,
            offset: &gameOffset,
            buffer: &gameLines
        )
        let rChanged = readDelta(
            url: LauncherPaths.runtimeLog(for: profile),
            source: .runtime,
            offset: &runtimeOffset,
            buffer: &runtimeLines
        )
        return gChanged || rChanged
    }

    private func readDelta(url: URL, source: LogSource, offset: inout UInt64, buffer: inout [LogLine]) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attrs[.size] as? UInt64 else {
            return false
        }

        // File was rotated or truncated on fresh launch
        if fileSize < offset {
            offset = 0
            buffer.removeAll(keepingCapacity: true)
        }
        if fileSize == offset { return false }

        // On initial load of a huge log, skip to the last 256 KB
        if offset == 0 && fileSize > 262_144 {
            offset = fileSize - 262_144
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            offset += UInt64(data.count)
            guard !data.isEmpty else { return false }

            let text = String(decoding: data, as: UTF8.self)
            let rawLines = text.components(separatedBy: .newlines)
            for raw in rawLines where !raw.isEmpty {
                let line = LogLine(id: nextID, source: source, text: raw, severity: LogLine.classify(raw))
                nextID += 1
                buffer.append(line)
            }
            if buffer.count > maxLines {
                buffer.removeFirst(buffer.count - maxLines)
            }
            return true
        } catch {
            return false
        }
    }
}
