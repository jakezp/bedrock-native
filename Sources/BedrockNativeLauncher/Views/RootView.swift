import SwiftUI

struct RootView: View {
    @Bindable var state: AppState

    private var blockIcon: NSImage? {
        AssetLoader.image(named: "minecraft-block", ext: "png")
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Theme.canvas.ignoresSafeArea()

            // Subtle ambient radial glow behind main canvas
            RadialGradient(
                colors: [
                    (state.isRunning ? Theme.emerald : Theme.metalCyan).opacity(0.11),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 30,
                endRadius: 560
            )
            .ignoresSafeArea()

            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.15)
                mainContent
            }

            if let toast = state.toast {
                toastView(toast)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: state.toast)
        .sheet(isPresented: $state.showSetupWizard) {
            SetupWizardView(state: state)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App Brand Header
            HStack(spacing: 11) {
                Group {
                    if let img = blockIcon {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "cube.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.emerald)
                    }
                }
                .frame(width: 34, height: 34)
                .shadow(color: Theme.emerald.opacity(0.35), radius: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Bedrock Native")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Apple Silicon · Metal")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.emerald.opacity(0.9))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 22)

            // Navigation Items
            VStack(spacing: 4) {
                ForEach(NavigationSection.allCases) { section in
                    sidebarItem(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Global Build Progress Banner (if importing / downloading)
            if let progress = state.buildProgress {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(progress.stage)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        if let frac = progress.fraction {
                            Text("\(Int(frac * 100))%")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.metalCyan)
                        }
                    }
                    ProgressView(value: progress.fraction ?? 0.5)
                        .tint(Theme.metalCyan)
                    Text(progress.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(2)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.cardElevated)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.metalCyan.opacity(0.35), lineWidth: 1))
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            // Live Sidebar Footer (only visible while Minecraft is running)
            if case .running(let version, _, _) = state.runState {
                runningSidebarFooter(version: version)
                    .padding(12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: 224)
        .background(Theme.sidebar.opacity(0.96))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: state.isRunning)
    }

    private func sidebarItem(_ section: NavigationSection) -> some View {
        let selected = state.selectedSection == section
        return Button {
            state.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? Theme.emerald : .white.opacity(0.58))
                    .frame(width: 20)
                Text(section.rawValue)
                    .font(.system(size: 13, weight: selected ? .bold : .medium, design: .rounded))
                    .foregroundStyle(selected ? .white : .white.opacity(0.75))
                Spacer()
                if section == .console && state.isRunning {
                    Circle()
                        .fill(Theme.emerald)
                        .frame(width: 6, height: 6)
                }
                if section == .worlds && (state.worlds.count + state.servers.count) > 0 {
                    Text("\(state.worlds.count + state.servers.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Theme.emerald.opacity(0.16) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? Theme.emerald.opacity(0.35) : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func runningSidebarFooter(version: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Theme.emerald).frame(width: 7, height: 7)
                Text("Minecraft \(version)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                if let tel = state.telemetry {
                    Text(String(format: "%.0f MB", tel.residentMemoryMB))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.metalCyan)
                }
            }
            HStack(spacing: 6) {
                Button("Focus") { state.focusGame() }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.metalCyan))
                    .controlSize(.small)
                Button("Stop") { state.stopGame(force: false) }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.coral))
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Theme.cardFill.opacity(0.9))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        )
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        switch state.selectedSection {
        case .play:
            PlayDashboardView(state: state)
        case .worlds:
            WorldsView(state: state)
        case .versions:
            VersionsView(state: state)
        case .performance:
            PerformanceView(state: state)
        case .console:
            ConsoleView(state: state)
        }
    }

    // MARK: - Toast

    private func toastView(_ toast: ToastMessage) -> some View {
        let color: Color = {
            switch toast.kind {
            case .success: return Theme.emerald
            case .info: return Theme.metalCyan
            case .warning: return Theme.amber
            case .error: return Theme.coral
            }
        }()
        let icon: String = {
            switch toast.kind {
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }()

        return HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                if let detail = toast.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(2)
                }
            }
            Button {
                state.toast = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.cardElevated.opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.5), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
        )
        .frame(maxWidth: 420)
    }
}
