import AppKit
import SwiftUI

struct ConsoleView: View {
    @Bindable var state: AppState
    @State private var selectedSource: LogSource = .game
    @State private var searchText = ""
    @State private var filterMode: FilterMode = .all
    @State private var autoScroll = true

    enum FilterMode: String, CaseIterable {
        case all = "All"
        case shims = "Shims"
        case issues = "Warnings & Errors"
    }

    private var activeLines: [LogLine] {
        let source = selectedSource == .game ? state.gameLogLines : state.runtimeLogLines
        return source.filter { line in
            switch filterMode {
            case .all: break
            case .shims:
                if line.severity != .shim && line.severity != .header { return false }
            case .issues:
                if line.severity != .warning && line.severity != .error { return false }
            }
            if !searchText.isEmpty {
                return line.text.localizedCaseInsensitiveContains(searchText)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            toolbar
            logCanvas
        }
        .padding(24)
    }

    private var toolbar: some View {
        GlassCard(padding: 12, cornerRadius: 14) {
            HStack(spacing: 12) {
                Picker("", selection: $selectedSource) {
                    Text("Game (\(state.gameLogLines.count))").tag(LogSource.game)
                    Text("PearRuntime (\(state.runtimeLogLines.count))").tag(LogSource.runtime)
                }
                .pickerStyle(.segmented)
                .frame(width: 280)

                Picker("", selection: $filterMode) {
                    ForEach(FilterMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 230)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Filter output…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))

                Toggle("Tail", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12, weight: .medium))

                Button {
                    let joined = activeLines.map(\.text).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(joined, forType: .string)
                    state.showToast(.info, "Copied \(activeLines.count) log lines")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .help("Copy visible log lines")

                Button {
                    let url = selectedSource == .game
                        ? LauncherPaths.launchLog(for: state.settings.selectedProfile)
                        : LauncherPaths.runtimeLog(for: state.settings.selectedProfile)
                    state.revealInFinder(url)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .help("Reveal log file in Finder")
            }
        }
    }

    private var logCanvas: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if activeLines.isEmpty {
                        Text("No log lines matching the current filter yet.")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(20)
                    } else {
                        ForEach(activeLines) { line in
                            Text(line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(color(for: line.severity))
                                .textSelection(.enabled)
                                .id(line.id)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.55))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            )
            .onChange(of: activeLines.last?.id) { _, lastID in
                if autoScroll, let lastID {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
        }
    }

    private func color(for severity: LogSeverity) -> Color {
        switch severity {
        case .header: return Theme.metalCyan
        case .shim: return Theme.emerald
        case .warning: return Theme.amber
        case .error: return Theme.coral
        case .normal: return .white.opacity(0.82)
        }
    }
}
