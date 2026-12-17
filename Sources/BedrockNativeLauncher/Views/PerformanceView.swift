import AppKit
import SwiftUI

struct PerformanceView: View {
    @Bindable var state: AppState
    @State private var showAdvanced = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                displaySection
                controlsSection
                advancedSection
                aboutSection
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Settings")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Changes take effect the next time you launch Minecraft.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            Button {
                state.updateSettings { s in
                    let keepVersion = s.selectedVersion
                    let keepProfile = s.selectedProfile
                    let keepStore = s.storeFront
                    s = LauncherSettings()
                    s.selectedVersion = keepVersion
                    s.selectedProfile = keepProfile
                    s.storeFront = keepStore
                }
                state.showToast(.info, "Restored default settings")
            } label: {
                Text("Reset Defaults")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(SecondaryGlassButtonStyle())
        }
    }

    // MARK: - Display & Performance

    private var displaySection: some View {
        settingsGroup("Display & Performance") {
            settingRow(
                title: "VSync",
                subtitle: "Sync frames to your \(state.systemInfo.displayRefreshHz) Hz display. Turn off for uncapped frame rates.",
                isOn: Binding(get: { state.settings.vsync }, set: { v in state.updateSettings { $0.vsync = v } })
            )

            rowDivider

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Frame Rate Limit")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                        Text("Cap maximum FPS or leave uncapped.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer()
                    Text(state.settings.frameLimit == 0 ? "Uncapped" : "\(state.settings.frameLimit) FPS")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.emerald)
                }

                HStack(spacing: 6) {
                    ForEach(LauncherSettings.allowedFrameLimits, id: \.self) { fps in
                        let selected = state.settings.frameLimit == fps
                        Button {
                            state.updateSettings { $0.frameLimit = fps }
                        } label: {
                            Text(fps == 0 ? "Uncapped" : "\(fps)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(selected ? .white : .white.opacity(0.62))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? Theme.emerald.opacity(0.24) : Color.white.opacity(0.045))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(selected ? Theme.emerald.opacity(0.8) : Color.white.opacity(0.06), lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)

            rowDivider

            settingRow(
                title: "Native Retina Scale",
                subtitle: "Render at crisp 1:1 macOS resolution instead of iPad scaling.",
                isOn: Binding(get: { state.settings.nativeScale }, set: { v in state.updateSettings { $0.nativeScale = v } })
            )

            rowDivider

            settingRow(
                title: "Stay Connected in Background",
                subtitle: "Keep worlds and multiplayer servers running when another window takes focus.",
                isOn: Binding(get: { state.settings.keepActive }, set: { v in state.updateSettings { $0.keepActive = v } })
            )
        }
    }

    // MARK: - Controls & Pointer

    private var controlsSection: some View {
        settingsGroup("Controls & Pointer") {
            settingRow(
                title: "Invert Mouse Scroll",
                subtitle: "Reverse scroll wheel direction for hotbar switching and menus.",
                isOn: Binding(get: { state.settings.invertScroll }, set: { v in state.updateSettings { $0.invertScroll = v } })
            )

            rowDivider

            settingRow(
                title: "Grab Pointer in Full Screen",
                subtitle: "Keep the cursor confined inside Minecraft when playing full screen.",
                isOn: Binding(get: { state.settings.fullscreenGrab }, set: { v in state.updateSettings { $0.fullscreenGrab = v } })
            )

            rowDivider

            settingRow(
                title: "Windowed Pointer Lock",
                subtitle: "Capture the mouse for first-person look in windowed mode.",
                isOn: Binding(get: { state.settings.pointerLock }, set: { v in state.updateSettings { $0.pointerLock = v } })
            )

            rowDivider

            settingRow(
                title: "Game Controller Support",
                subtitle: "Forward Xbox, DualSense, and MFi controllers directly to Minecraft.",
                isOn: Binding(get: { state.settings.controllerCompat }, set: { v in state.updateSettings { $0.controllerCompat = v } })
            )
        }
    }

    // MARK: - Advanced (Collapsible)

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAdvanced.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 12)
                    Text("ADVANCED")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.2)
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)

            if showAdvanced {
                GlassCard(padding: 16, cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        settingRow(
                            title: "Live Window Resize",
                            subtitle: "Resize the Metal renderer dynamically while dragging the window.",
                            isOn: Binding(get: { state.settings.engineResize }, set: { v in state.updateSettings { $0.engineResize = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "Resize Texture Recovery",
                            subtitle: "Rebuild Ore UI textures after resize or full screen transitions.",
                            isOn: Binding(get: { state.settings.resizeRecovery }, set: { v in state.updateSettings { $0.resizeRecovery = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "Silence Key Beeps & Esc Exit",
                            subtitle: "Suppress unhandled key beeps and keep Esc inside the game.",
                            isOn: Binding(get: { state.settings.quietKeys }, set: { v in state.updateSettings { $0.quietKeys = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "macOS System Cursor",
                            subtitle: "Use the standard pointer instead of iPad button snapping.",
                            isOn: Binding(get: { state.settings.systemPointer }, set: { v in state.updateSettings { $0.systemPointer = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "Clean Exit",
                            subtitle: "Bypass shutdown destructor hangs when quitting Minecraft.",
                            isOn: Binding(get: { state.settings.cleanExit }, set: { v in state.updateSettings { $0.cleanExit = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "Auto-Clean Stuck Exit Process",
                            subtitle: "Automatically clear hung exit processes so relaunch never blocks.",
                            isOn: Binding(get: { state.settings.autoReapGhostProcess }, set: { v in state.updateSettings { $0.autoReapGhostProcess = v } })
                        )
                        rowDivider
                        settingRow(
                            title: "Verbose Runtime Diagnostics",
                            subtitle: "Write extra debug logs to pearruntime.log.",
                            isOn: Binding(get: { state.settings.diagnostics }, set: { v in state.updateSettings { $0.diagnostics = v } })
                        )
                        rowDivider
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Custom Environment Variables")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                            Text("Optional KEY=VALUE pairs, one per line.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.5))
                            TextEditor(text: Binding(
                                get: { state.settings.customEnvText },
                                set: { val in state.updateSettings { $0.customEnvText = val } }
                            ))
                            .font(.system(size: 11.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(minHeight: 62)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.32))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                            )
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - About & Licenses

    private var aboutSection: some View {
        settingsGroup("About & Licenses") {
            let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Bedrock Native v\(appVersion)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("GNU AGPL-3.0-only")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Text("Free software provided without warranty. Runtime shims derived from Blockintosh (multision/BedrockOnMacOS, AGPL-3.0-only) and compiled with PearRuntime (denizomer10/PearRuntime, MIT). Not an official Minecraft product; not affiliated with Mojang, Microsoft, or Apple.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if let licenseURL = Bundle.main.resourceURL?.appendingPathComponent("licenses/LICENSE"),
                       FileManager.default.fileExists(atPath: licenseURL.path) {
                        Button("View License") {
                            NSWorkspace.shared.open(licenseURL)
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                    }
                    if let noticesURL = Bundle.main.resourceURL?.appendingPathComponent("licenses/THIRD_PARTY_NOTICES.md"),
                       FileManager.default.fileExists(atPath: noticesURL.path) {
                        Button("Third-Party Notices") {
                            NSWorkspace.shared.open(noticesURL)
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                    }
                    if let repoURL = URL(string: "https://github.com/jakezp/bedrock-native") {
                        Button("Source Code on GitHub") {
                            NSWorkspace.shared.open(repoURL)
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Components

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 4)

            GlassCard(padding: 16, cornerRadius: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
            }
        }
    }

    private func settingRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.emerald)
        }
    }

    private var rowDivider: some View {
        Divider().opacity(0.12)
    }
}
