import AppKit
import SwiftUI

@main
struct BedrockNativeLauncherApp: App {
    @State private var state = AppState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        GameProcessController.raiseFileDescriptorLimit()
    }

    var body: some Scene {
        Window("Bedrock Native", id: "launcher") {
            RootView(state: state)
                .frame(minWidth: 920, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandMenu("Minecraft") {
                if state.isRunning {
                    Button("Focus Minecraft") { state.focusGame() }
                        .keyboardShortcut(.return, modifiers: .command)
                    Button("Stop Minecraft") { state.stopGame(force: false) }
                        .keyboardShortcut(".", modifiers: .command)
                    Button("Force Quit Minecraft") { state.stopGame(force: true) }
                        .keyboardShortcut(".", modifiers: [.command, .option])
                } else {
                    Button("Play Minecraft") { state.launchGame() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(state.activeBuild == nil || state.isBusy)
                }

                Divider()

                Button("Guided Setup Wizard…") { state.showSetupWizard = true }
                Button("Refresh Builds & Worlds") { state.refreshAll() }
                    .keyboardShortcut("r", modifiers: .command)
            }

            CommandMenu("Navigate") {
                Button("Play Dashboard") { state.selectedSection = .play }.keyboardShortcut("1", modifiers: .command)
                Button("Worlds & Servers") { state.selectedSection = .worlds }.keyboardShortcut("2", modifiers: .command)
                Button("Versions") { state.selectedSection = .versions }.keyboardShortcut("3", modifiers: .command)
                Button("Settings") { state.selectedSection = .performance }.keyboardShortcut("4", modifiers: .command)
                Button("Live Console") { state.selectedSection = .console }.keyboardShortcut("5", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView(state: state)
        } label: {
            Image(systemName: state.isRunning ? "cube.fill" : "cube")
        }
    }
}
