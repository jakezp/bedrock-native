import SwiftUI

struct PlayDashboardView: View {
    @Bindable var state: AppState
    @State private var heroHover = false

    private var heroImage: NSImage? {
        AssetLoader.image(named: "hero-art", ext: "webp")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroBanner

                if case .running(_, let pid, let startedAt) = state.runState {
                    liveTelemetrySection(pid: pid, startedAt: startedAt)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                quickControlsBar
                environmentHealthGrid
            }
            .padding(24)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: state.runState)
    }

    // MARK: - Hero Banner

    private var heroBanner: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let img = heroImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .scaleEffect(heroHover ? 1.03 : 1.0)
                        .animation(.easeInOut(duration: 0.9), value: heroHover)
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.06, green: 0.22, blue: 0.18), Theme.canvas],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .frame(height: 310)
            .clipped()

            // Rich multi-stop dark obsidian + subtle emerald scrim
            LinearGradient(
                stops: [
                    .init(color: Theme.canvas.opacity(0.18), location: 0.0),
                    .init(color: Theme.canvas.opacity(0.45), location: 0.42),
                    .init(color: Theme.canvas.opacity(0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [Theme.canvas.opacity(0.75), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Top badges
            VStack {
                HStack(spacing: 8) {
                    heroStatusPill
                    StatusPill(text: "\(state.systemInfo.chipName) · Metal Native", color: Theme.metalCyan)
                    Spacer()
                    StatusPill(text: "\(state.systemInfo.displayRefreshHz) Hz Display", color: .white.opacity(0.85))
                }
                Spacer()
            }
            .padding(20)

            // Bottom title + primary action bar
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MINECRAFT: BEDROCK EDITION")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.8)
                        .foregroundStyle(Theme.emerald)

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(state.activeBuild.map { "Minecraft \($0.version)" } ?? "No Build Installed")
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)

                        if state.activeBuild != nil {
                            Text("arm64 · iOS Catalyst")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }

                    Text("Zero Wine, Rosetta, or GL translation — native Apple Silicon arm64 rendered directly on Metal.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.72))
                }

                // Action Bar
                HStack(spacing: 12) {
                    primaryActionButtons
                    Spacer(minLength: 12)
                    versionAndProfilePickers
                }
            }
            .padding(22)
        }
        .frame(height: 310)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Theme.emerald.opacity(state.isRunning ? 0.45 : 0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 22, y: 10)
        .onHover { heroHover = $0 }
    }

    @ViewBuilder
    private var heroStatusPill: some View {
        switch state.runState {
        case .idle:
            if state.activeBuild == nil {
                StatusPill(text: "SETUP REQUIRED", color: Theme.amber)
            } else {
                StatusPill(text: "READY TO LAUNCH", color: Theme.emerald)
            }
        case .launching(let ver):
            StatusPill(text: "STARTING \(ver)…", color: Theme.amber, pulsing: true)
        case .running(let ver, _, _):
            StatusPill(text: "RUNNING · \(ver)", color: Theme.emerald, pulsing: true)
        case .stopping:
            StatusPill(text: "STOPPING…", color: Theme.amber, pulsing: true)
        }
    }

    @ViewBuilder
    private var primaryActionButtons: some View {
        switch state.runState {
        case .idle:
            if state.activeBuild == nil {
                HStack(spacing: 10) {
                    Button {
                        state.showSetupWizard = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 14, weight: .bold))
                            Text("Run Guided Setup")
                        }
                    }
                    .buttonStyle(PrimaryPlayButtonStyle())
                    .disabled(state.isBusy)

                    Button {
                        state.selectedSection = .versions
                    } label: {
                        Label("Import .ipa", systemImage: "doc.zipper")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
            } else {
                Button {
                    state.launchGame()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text("Play Minecraft")
                        Text("⌘⏎")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.22)))
                    }
                }
                .buttonStyle(PrimaryPlayButtonStyle())
                .disabled(state.isBusy)
            }

        case .launching:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("Launching on Metal…")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardElevated))

        case .running:
            HStack(spacing: 10) {
                Button {
                    state.focusGame()
                } label: {
                    Label("Focus Game", systemImage: "macwindow.on.rectangle")
                }
                .buttonStyle(PrimaryPlayButtonStyle(gradient: Theme.metalGradient, glowColor: Theme.metalCyan))

                Button {
                    state.stopGame(force: false)
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.amber))
                .help("Ask Minecraft to quit cleanly (Cmd+Q equivalent, saves worlds)")

                Button {
                    state.stopGame(force: true)
                } label: {
                    Label("Force Quit", systemImage: "xmark.octagon.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.coral))
                .help("Immediately terminate process (SIGKILL)")
            }

        case .stopping:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.amber)
                Text("Closing Minecraft…")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cardElevated))
        }
    }

    private var versionAndProfilePickers: some View {
        HStack(spacing: 8) {
            if !state.builds.isEmpty {
                Menu {
                    ForEach(state.builds) { build in
                        Button {
                            state.updateSettings { $0.selectedVersion = build.version }
                        } label: {
                            HStack {
                                Text("Minecraft \(build.version)")
                                if build.version == state.activeBuild?.version {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "cube.fill")
                            .foregroundStyle(Theme.emerald)
                        Text(state.activeBuild?.version ?? "Version")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                            .opacity(0.6)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    )
                }
                .menuStyle(.borderlessButton)
                .disabled(state.isRunning)
            }

            Menu {
                ForEach(state.profiles) { profile in
                    Button {
                        state.selectProfile(profile.name)
                    } label: {
                        HStack {
                            Text(profile.displayName)
                            if profile.name == state.settings.selectedProfile {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(Theme.metalCyan)
                    Text(state.settings.selectedProfile == "poc" ? "Default" : state.settings.selectedProfile)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .opacity(0.6)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                )
            }
            .menuStyle(.borderlessButton)
            .disabled(state.isRunning)
        }
    }

    // MARK: - Live Telemetry

    private func liveTelemetrySection(pid: pid_t, startedAt: Date) -> some View {
        VStack(spacing: 12) {
            if state.telemetry?.isGhostSuspected == true {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.amber)
                        .font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stuck shutdown process detected")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                        Text(state.settings.autoReapGhostProcess
                             ? "Auto-cleaning hung exit process so you can relaunch right away…"
                             : "Minecraft closed with an exit exception and is stuck at 0% CPU.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button("Force Quit Now") {
                        state.stopGame(force: true)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.coral))
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.amber.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.amber.opacity(0.45), lineWidth: 1))
                )
            }

            HStack(spacing: 12) {
                telemetryCard(
                    title: "UPTIME",
                    value: formatDuration(state.telemetry?.uptime ?? Date().timeIntervalSince(startedAt)),
                    icon: "clock.fill",
                    accent: Theme.emerald
                )
                telemetryCard(
                    title: "MEMORY",
                    value: String(format: "%.0f MB", state.telemetry?.residentMemoryMB ?? 0),
                    icon: "memorychip.fill",
                    accent: Theme.metalCyan
                )
                telemetryCard(
                    title: "CPU LOAD",
                    value: String(format: "%.1f%%", state.telemetry?.cpuPercent ?? 0),
                    icon: "cpu.fill",
                    accent: Theme.amber
                )
                telemetryCard(
                    title: "THREADS",
                    value: "\(state.telemetry?.threadCount ?? 0)",
                    icon: "point.3.connected.trianglepath.dotted",
                    accent: .purple
                )
                telemetryCard(
                    title: "PROCESS ID",
                    value: "#\(pid)",
                    icon: "number.circle.fill",
                    accent: .white.opacity(0.8)
                )
            }
        }
    }

    private func telemetryCard(title: String, value: String, icon: String, accent: Color) -> some View {
        GlassCard(padding: 14, cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(title)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Quick Controls Bar

    private var quickControlsBar: some View {
        GlassCard(padding: 16, cornerRadius: 16) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Quick Frame Pacing & Display")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Applied automatically on launch · \(state.settings.framePacingSummary)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.58))
                }

                Spacer()

                // VSync Toggle
                Toggle(isOn: Binding(
                    get: { state.settings.vsync },
                    set: { val in state.updateSettings { $0.vsync = val } }
                )) {
                    Text("VSync")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.emerald)

                Divider().frame(height: 22).opacity(0.25)

                // FPS Cap Picker
                HStack(spacing: 6) {
                    Text("FPS Cap")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Picker("", selection: Binding(
                        get: { state.settings.frameLimit },
                        set: { val in state.updateSettings { $0.frameLimit = val } }
                    )) {
                        Text("Uncapped").tag(0)
                        ForEach([60, 90, 120, 144, 165, 240], id: \.self) { fps in
                            Text("\(fps) FPS").tag(fps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 106)
                }

                Divider().frame(height: 22).opacity(0.25)

                // 1:1 Retina Scale
                Toggle(isOn: Binding(
                    get: { state.settings.nativeScale },
                    set: { val in state.updateSettings { $0.nativeScale = val } }
                )) {
                    Text("1:1 Scale")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.metalCyan)
            }
        }
    }

    // MARK: - Environment Health Grid

    private var environmentHealthGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            healthCard(
                icon: "cpu.fill",
                accent: Theme.metalCyan,
                title: "Apple Silicon & Metal",
                primary: "\(state.systemInfo.gpuName) · \(state.systemInfo.memoryGB) GB RAM",
                secondary: "\(state.systemInfo.macOSVersion) · \(state.systemInfo.coreCount) cores · \(state.systemInfo.displayRefreshHz) Hz",
                ok: true
            )

            healthCard(
                icon: "bolt.shield.fill",
                accent: Theme.emerald,
                title: "Native Runtime",
                primary: state.runtimeInfo.map { "PearRuntime \($0.version)" } ?? "Not Built",
                secondary: state.runtimeInfo.map { "Commit \($0.commit) · \($0.dylibSizeKB) KB · \(state.settings.activeShimCount) shims on" } ?? "Missing libPearRuntime.dylib",
                ok: state.runtimeInfo != nil
            )

            healthCard(
                icon: "shippingbox.fill",
                accent: .purple,
                title: "Active Catalyst Bundle",
                primary: state.activeBuild.map { "Minecraft \($0.version) (\($0.buildNumber))" } ?? "No IPA Installed",
                secondary: state.activeBuild.map {
                    "\($0.binaryCount) arm64 binaries · \($0.isPreparedUpToDate ? "Prepared & signed" : "Will prepare on launch")"
                } ?? "Drop a decrypted IPA in Versions",
                ok: state.activeBuild != nil
            )

            healthCard(
                icon: "arrow.down.app.fill",
                accent: Theme.amber,
                title: "App Store Updates (ipsw)",
                primary: state.ipswStatus.binaryPath != nil ? "ipsw v\(state.ipswStatus.version ?? "?")" : "ipsw Not Installed",
                secondary: state.ipswStatus.isReadyToAcquire
                    ? "FairPlay authorized · Apple Account signed in (\(state.settings.storeFront))"
                    : "Auth: \(state.ipswStatus.authorized ? "OK" : "Missing") · Sign-in: \(state.ipswStatus.signedIn ? "OK" : "Needed")",
                ok: state.ipswStatus.isReadyToAcquire
            )
        }
    }

    private func healthCard(icon: String, accent: Color, title: String, primary: String, secondary: String, ok: Bool) -> some View {
        GlassCard(padding: 16, cornerRadius: 16) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(accent.opacity(0.16))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                        Spacer()
                        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(ok ? Theme.emerald : Theme.amber)
                    }
                    Text(primary)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(secondary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(2)
                }
            }
        }
    }
}
