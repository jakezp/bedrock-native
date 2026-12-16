import SwiftUI
import UniformTypeIdentifiers

struct VersionsView: View {
    @Bindable var state: AppState
    @State private var isDropTargeted = false
    @State private var buildToDelete: InstalledBuild?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                acquireAndImportHeader
                installedBuildsList
                runtimeCard
            }
            .padding(24)
        }
        .alert("Remove Minecraft \(buildToDelete?.version ?? "")?", isPresented: Binding(
            get: { buildToDelete != nil },
            set: { if !$0 { buildToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { buildToDelete = nil }
            Button("Delete Build", role: .destructive) {
                if let b = buildToDelete {
                    state.deleteBuild(b)
                }
                buildToDelete = nil
            }
        } message: {
            Text("This removes the kept IPA and prepared Catalyst app bundle. Your saved worlds and profile data are never touched.")
        }
    }

    private var acquireAndImportHeader: some View {
        HStack(spacing: 14) {
            // App Store / ipsw card
            GlassCard(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("App Store Download (ipsw)", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        StatusPill(
                            text: state.setupStatus.isReadyForAppStore
                                ? "READY"
                                : "\(state.setupStatus.completedStepCount)/6 SETUP",
                            color: state.setupStatus.isReadyForAppStore ? Theme.emerald : Theme.amber
                        )
                    }

                    Text(state.setupStatus.isReadyForAppStore
                         ? "Download, decrypt, and prepare your owned iOS copy of Minecraft directly from the App Store."
                         : "Use the Guided Setup Wizard to install Homebrew, ipsw, FairPlay authorization, and Apple sign-in automatically.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))

                    HStack(spacing: 10) {
                        Button {
                            state.showSetupWizard = true
                        } label: {
                            Label(
                                state.setupStatus.isReadyForAppStore ? "Setup Wizard…" : "Run Setup Wizard…",
                                systemImage: "wand.and.stars"
                            )
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: state.setupStatus.isReadyForAppStore ? .white : Theme.emerald))

                        Spacer()

                        Button {
                            state.acquireLatestFromAppStore()
                        } label: {
                            Label("Download Latest", systemImage: "icloud.and.arrow.down.fill")
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                        .disabled(!state.setupStatus.isReadyForAppStore || state.isRunning || state.isBusy)
                    }
                }
            }

            // Drag & Drop IPA card
            GlassCard(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Import Decrypted .ipa", systemImage: "doc.zipper")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        if isDropTargeted {
                            StatusPill(text: "DROP TO IMPORT", color: Theme.metalCyan)
                        }
                    }

                    Text("Drag a decrypted Minecraft .ipa here or browse to verify Mach-O headers and convert it to Mac Catalyst.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))

                    HStack {
                        Spacer()
                        Button {
                            pickIPAFile()
                        } label: {
                            Label("Choose .ipa File…", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.metalCyan))
                        .disabled(state.isRunning || state.isBusy)
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isDropTargeted ? Theme.metalCyan : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            )
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "ipa" else { return }
                    Task { @MainActor in
                        state.importIPA(url: url)
                    }
                }
                return true
            }
        }
    }

    private var installedBuildsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("INSTALLED VERSIONS")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button {
                    state.refreshAll()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
            }

            if state.builds.isEmpty {
                GlassCard(padding: 28) {
                    Text("No Minecraft iOS builds installed yet. Download via ipsw or drop a decrypted .ipa above.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(state.builds) { build in
                    buildRow(build)
                }
            }
        }
    }

    private func buildRow(_ build: InstalledBuild) -> some View {
        let isSelected = build.version == state.activeBuild?.version
        return GlassCard(padding: 16, cornerRadius: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? Theme.emerald.opacity(0.20) : Color.white.opacity(0.06))
                        .frame(width: 44, height: 44)
                    Image(systemName: "cube.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(isSelected ? Theme.emerald : .white.opacity(0.6))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Minecraft \(build.version)")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(build.buildNumber)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                        if isSelected {
                            StatusPill(text: "ACTIVE", color: Theme.emerald)
                        }
                        if build.isPreparedUpToDate {
                            StatusPill(text: "CATALYST READY", color: Theme.metalCyan)
                        } else {
                            StatusPill(text: "NEEDS PREPARE", color: Theme.amber)
                        }
                    }

                    HStack(spacing: 12) {
                        Text("\(build.binaryCount) arm64 binaries")
                        Text("·")
                        Text(String(format: "%.0f MB on disk", build.totalSizeMB))
                        Text("·")
                        Text("SHA \(build.sha256.prefix(10))")
                            .font(.system(size: 11, design: .monospaced))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.58))
                }

                Spacer()

                HStack(spacing: 8) {
                    if !isSelected {
                        Button("Use") {
                            state.updateSettings { $0.selectedVersion = build.version }
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                        .disabled(state.isRunning)
                    }

                    Button {
                        state.reprepareBuild(build)
                    } label: {
                        Image(systemName: "wrench.and.screwdriver.fill")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .help("Re-run Catalyst Mach-O conversion & ad-hoc signing")
                    .disabled(state.isRunning || state.isBusy)

                    Button {
                        state.revealInFinder(build.ipaURL.deletingLastPathComponent())
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .help("Reveal IPA in Finder")

                    Button {
                        buildToDelete = build
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.coral))
                    .help("Remove build")
                    .disabled(state.isRunning || state.isBusy)
                }
            }
        }
    }

    private var runtimeCard: some View {
        GlassCard(padding: 16) {
            HStack(spacing: 14) {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.metalCyan)
                    .frame(width: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text("PearRuntime Catalyst Bridge")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if let rt = state.runtimeInfo {
                        Text("\(rt.version) · commit \(rt.commit) · \(rt.dylibSizeKB) KB · built against \(rt.sdk)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                        if !rt.modules.isEmpty {
                            Text("Modules: \(rt.modules.joined(separator: ", "))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    } else {
                        Text("libPearRuntime.dylib not found under Application Support/BedrockOnMacOS/ios/runtime.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.coral)
                    }
                }
                Spacer()
                if let rt = state.runtimeInfo {
                    Button("Finder") {
                        state.revealInFinder(rt.directory)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
        }
    }

    private func pickIPAFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            state.importIPA(url: url)
        }
    }
}
