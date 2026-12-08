import AppKit
import SwiftUI

struct MenuBarView: View {
    @Bindable var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .running(let version, let pid, _) = state.runState {
                Text("Minecraft \(version) Running (PID \(pid))")
                    .font(.headline)
                if let tel = state.telemetry {
                    Text(String(format: "%.0f MB RAM · %.1f%% CPU · %@", tel.residentMemoryMB, tel.cpuPercent, formatDuration(tel.uptime)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Button("Focus Minecraft Window") {
                    state.focusGame()
                }
                Button("Stop Minecraft (Save & Quit)") {
                    state.stopGame(force: false)
                }
                Button("Force Quit Minecraft") {
                    state.stopGame(force: true)
                }
            } else {
                Text(state.activeBuild.map { "Minecraft \($0.version) · Metal Native" } ?? "Bedrock Native")
                    .font(.headline)
                Text(state.settings.framePacingSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                Button("Play Minecraft") {
                    state.launchGame()
                }
                .disabled(state.activeBuild == nil || state.isBusy)
            }

            Divider()

            Button("Open Launcher Window") {
                openWindow(id: "launcher")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Reveal Worlds in Finder") {
                state.revealInFinder(LauncherPaths.worldsDir(for: state.settings.selectedProfile))
            }

            Divider()

            Button("Quit Bedrock Native") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
