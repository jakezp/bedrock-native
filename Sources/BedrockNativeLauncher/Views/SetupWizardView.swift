import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SetupWizardView: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss

    private enum AdminPromptPurpose: Identifiable {
        case homebrew
        case fairplayAuth
        var id: String {
            switch self {
            case .homebrew: return "homebrew"
            case .fairplayAuth: return "fairplayAuth"
            }
        }
    }

    @State private var adminPrompt: AdminPromptPurpose?
    @State private var showAppleSignInSheet = false
    @State private var showFullLogs = false
    @State private var twoFACode = ""

    private var status: SetupStatus { state.setupStatus }
    private var isStepRunning: Bool { state.activeSetupStep != nil || state.buildProgress != nil }

    private var nextRequiredStep: SetupStepID {
        if !status.cltInstalled { return .clt }
        if !status.isBrewInstalled && !status.isIpswReady { return .homebrew }
        if !status.isIpswReady { return .ipsw }
        if !status.macPrepared { return .prepareMac }
        if !status.fairplayAuthorized { return .fairplayAuth }
        if !status.appleSignedIn { return .appleSignIn }
        return .downloadMinecraft
    }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.14)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let error = state.setupError {
                            errorBanner(error)
                        }

                        step1CLT
                        step2Homebrew
                        step3Ipsw
                        step4PrepareMac
                        step5FairPlayAuth
                        step6AppleSignIn
                        step7DownloadOrPlay

                        if !state.setupLogs.isEmpty {
                            liveLogPanel
                        }

                        manualIPAFooter
                    }
                    .padding(22)
                }
            }
        }
        .frame(width: 720, height: 660)
        .preferredColorScheme(.dark)
        .onAppear {
            state.refreshSetupStatus()
        }
        .sheet(item: $adminPrompt) { purpose in
            AdminPasswordSheet(
                title: purpose == .homebrew ? "Install Homebrew" : "Export FairPlay Authorization",
                explanation: purpose == .homebrew
                    ? "Homebrew needs your macOS administrator password to create /opt/homebrew. Your password is used once via a temporary askpass helper and is never stored or logged."
                    : "ipsw uses a short-lived helper with macOS administrator approval to read your local App Store FairPlay receipt. Your password is used once and is never stored or logged.",
                actionTitle: purpose == .homebrew ? "Install Homebrew" : "Export Authorization"
            ) { password in
                adminPrompt = nil
                switch purpose {
                case .homebrew:
                    state.runInstallHomebrew(adminPassword: password)
                case .fairplayAuth:
                    state.runExportFairPlayAuth(adminPassword: password)
                }
            }
        }
        .sheet(isPresented: $showAppleSignInSheet) {
            AppleSignInSheet { appleID, password in
                showAppleSignInSheet = false
                state.runAppleSignIn(appleID: appleID, password: password)
            }
        }
        .sheet(isPresented: Binding(
            get: { state.pending2FAPrompt != nil },
            set: { shown in
                if !shown && state.pending2FAPrompt != nil {
                    twoFACode = ""
                    state.cancel2FACode()
                }
            }
        )) {
            TwoFactorSheet(
                prompt: state.pending2FAPrompt ?? "Enter the 6-digit verification code sent to your trusted Apple device.",
                code: $twoFACode,
                onSubmit: {
                    let trimmed = twoFACode.trimmingCharacters(in: .whitespacesAndNewlines)
                    twoFACode = ""
                    state.submit2FACode(trimmed)
                },
                onCancel: {
                    twoFACode = ""
                    state.cancel2FACode()
                }
            )
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.emerald.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.emerald)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Guided Setup")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("One-time setup to download and run your owned iOS copy of Minecraft natively on Metal.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.58))
            }

            Spacer()

            StatusPill(
                text: status.isReadyForAppStore ? "ALL SET" : "\(status.completedStepCount) OF 6 READY",
                color: status.isReadyForAppStore ? Theme.emerald : Theme.amber
            )

            Button {
                state.refreshSetupStatus()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            .help("Re-check installed tools & auth status")
            .disabled(isStepRunning)

            Button("Done") {
                dismiss()
            }
            .buttonStyle(SecondaryGlassButtonStyle())
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        GlassCard(padding: 14, cornerRadius: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.amber)
                        .font(.system(size: 15))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Setup Needs Attention")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        state.setupError = nil
                        state.setupErrorNeedsAppStore = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.5))
                }

                if state.setupErrorNeedsAppStore {
                    HStack(spacing: 10) {
                        Button {
                            SetupManager.openMacAppStore()
                        } label: {
                            Label("Open Mac App Store", systemImage: "bag.fill")
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.metalCyan))

                        Text("Sign in, download any free iPhone/iPad app once, then retry Step 5.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.amber.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Steps 1–6

    private var step1CLT: some View {
        stepCard(
            number: 1,
            title: "Xcode Command Line Tools",
            subtitle: status.cltInstalled
                ? "Apple's vtool & codesign are ready for Mac Catalyst conversion."
                : "Required to convert Minecraft's iOS binary to Mac Catalyst (and install Homebrew).",
            done: status.cltInstalled,
            running: state.activeSetupStep == .clt,
            highlighted: nextRequiredStep == .clt
        ) {
            if state.activeSetupStep == .clt {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Click Install in Apple's popup…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.7))
                    Button("Cancel") { state.cancelWaitingForCLT() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
            } else if !status.cltInstalled {
                Button {
                    state.runInstallCLT()
                } label: {
                    Label("Install Tools", systemImage: "hammer.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                .disabled(isStepRunning)
            }
        }
    }

    private var step2Homebrew: some View {
        let done = status.isBrewInstalled || status.isIpswReady
        return stepCard(
            number: 2,
            title: "Homebrew Package Manager",
            subtitle: status.brewPath.map { "Installed at \($0)" }
                ?? (done ? "Not needed — ipsw is already installed."
                    : "Used to install blacktop/tap/ipsw cleanly in one click."),
            done: done,
            running: state.activeSetupStep == .homebrew,
            highlighted: nextRequiredStep == .homebrew
        ) {
            if state.activeSetupStep == .homebrew {
                runningBadge("Installing Homebrew…")
            } else if !done {
                Button {
                    adminPrompt = .homebrew
                } label: {
                    Label("Install Homebrew…", systemImage: "mug.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                .disabled(isStepRunning || !status.cltInstalled)
            }
        }
    }

    private var step3Ipsw: some View {
        let wrongTap = status.ipswPath != nil && !status.ipswFromBlacktopTap
        let subtitle: String = {
            if status.isIpswReady {
                return "blacktop/tap/ipsw \(status.ipswVersion ?? "") with FairPlay decryption is ready."
            }
            if wrongTap {
                return "Installed ipsw is from homebrew-core (lacks FairPlay). Click to switch to blacktop/tap/ipsw."
            }
            return "Automatically taps, trusts, and installs blacktop/tap/ipsw with FairPlay support."
        }()

        return stepCard(
            number: 3,
            title: "App Store Downloader (blacktop/tap/ipsw)",
            subtitle: subtitle,
            done: status.isIpswReady,
            running: state.activeSetupStep == .ipsw,
            highlighted: nextRequiredStep == .ipsw
        ) {
            if state.activeSetupStep == .ipsw {
                runningBadge("Installing ipsw…")
            } else if !status.isIpswReady {
                Button {
                    state.runInstallIpsw()
                } label: {
                    Label(wrongTap ? "Switch to FairPlay ipsw" : "Install ipsw", systemImage: "arrow.down.app.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: wrongTap ? Theme.amber : Theme.emerald))
                .disabled(isStepRunning || !status.isBrewInstalled)
            }
        }
    }

    private var step4PrepareMac: some View {
        stepCard(
            number: 4,
            title: "Prepare This Mac (~300 MB)",
            subtitle: status.macPrepared
                ? "Apple FairPlay support files are downloaded and this Mac is registered."
                : "Downloads Apple's support files (~300 MB) and registers this Mac for IPA downloads.",
            done: status.macPrepared,
            running: state.activeSetupStep == .prepareMac,
            highlighted: nextRequiredStep == .prepareMac
        ) {
            if state.activeSetupStep == .prepareMac {
                runningBadge("Downloading (~300 MB)…")
            } else if !status.macPrepared {
                Button {
                    state.runPrepareMac()
                } label: {
                    Label("Prepare Mac", systemImage: "laptopcomputer.and.arrow.down")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                .disabled(isStepRunning || !status.isIpswReady)
            }
        }
    }

    private var step5FairPlayAuth: some View {
        stepCard(
            number: 5,
            title: "Export Local FairPlay Authorization",
            subtitle: status.fairplayAuthorized
                ? "Local authorization saved to ~/.config/ipsw/fairplay/authorization.fpauth."
                : "Reads your Mac App Store FairPlay receipt (requires admin approval and at least one iPhone/iPad app downloaded from the Mac App Store).",
            done: status.fairplayAuthorized,
            running: state.activeSetupStep == .fairplayAuth,
            highlighted: nextRequiredStep == .fairplayAuth
        ) {
            if state.activeSetupStep == .fairplayAuth {
                runningBadge("Exporting auth…", cancellable: true)
            } else {
                HStack(spacing: 8) {
                    if !status.fairplayAuthorized {
                        Button {
                            SetupManager.openMacAppStore()
                        } label: {
                            Label("App Store", systemImage: "bag")
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                        .help("Open Mac App Store to sign in or download any free iPhone/iPad app once")
                    }

                    Button {
                        adminPrompt = .fairplayAuth
                    } label: {
                        Label(status.fairplayAuthorized ? "Re-export…" : "Export Auth…", systemImage: "key.fill")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: status.fairplayAuthorized ? .white : Theme.emerald))
                    .disabled(isStepRunning || !status.isIpswReady)
                }
            }
        }
    }

    private var step6AppleSignIn: some View {
        stepCard(
            number: 6,
            title: "Sign In to Your Apple Account",
            subtitle: status.appleSignedIn
                ? "Signed in (credentials saved in your macOS Keychain by ipsw)."
                : "Sign in with the Apple Account that owns Minecraft for iOS. Supports Apple 2FA verification popups.",
            done: status.appleSignedIn,
            running: state.activeSetupStep == .appleSignIn,
            highlighted: nextRequiredStep == .appleSignIn
        ) {
            if state.activeSetupStep == .appleSignIn {
                runningBadge(state.pending2FAPrompt != nil ? "Waiting for 2FA…" : "Signing in…", cancellable: true)
            } else {
                Button {
                    showAppleSignInSheet = true
                } label: {
                    Label(status.appleSignedIn ? "Switch Account…" : "Sign In…", systemImage: "person.badge.key.fill")
                }
                .buttonStyle(SecondaryGlassButtonStyle(tint: status.appleSignedIn ? .white : Theme.emerald))
                .disabled(isStepRunning || !status.isIpswReady)
            }
        }
    }

    // MARK: - Step 7: Final Download / Play

    private var step7DownloadOrPlay: some View {
        GlassCard(padding: 18, cornerRadius: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((state.activeBuild != nil ? Theme.emerald : Theme.metalCyan).opacity(0.18))
                        .frame(width: 42, height: 42)
                    Image(systemName: state.activeBuild != nil ? "checkmark.seal.fill" : "icloud.and.arrow.down.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(state.activeBuild != nil ? Theme.emerald : Theme.metalCyan)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let build = state.activeBuild {
                        Text("Minecraft \(build.version) is Ready!")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Converted to Mac Catalyst and signed for Apple Silicon Metal.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                    } else if let progress = state.buildProgress {
                        Text(progress.stage)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(progress.detail)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                        ProgressView(value: progress.fraction ?? 0.3)
                            .tint(Theme.emerald)
                            .padding(.top, 2)
                    } else {
                        Text("Download & Prepare Minecraft")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(status.isReadyForAppStore
                             ? "Downloads your owned iOS copy, decrypts it locally, and prepares it for Metal."
                             : "Complete Steps 1–6 above to unlock one-click App Store download.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                }

                Spacer()

                if state.activeBuild != nil && state.buildProgress == nil {
                    Button {
                        dismiss()
                        state.launchGame()
                    } label: {
                        Label("Play Now", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryPlayButtonStyle())
                } else {
                    Button {
                        state.acquireLatestFromAppStore()
                    } label: {
                        Label("Download Minecraft", systemImage: "icloud.and.arrow.down.fill")
                    }
                    .buttonStyle(PrimaryPlayButtonStyle())
                    .disabled(!status.isReadyForAppStore || isStepRunning || state.isRunning)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    (status.isReadyForAppStore ? Theme.emerald : Theme.border).opacity(status.isReadyForAppStore ? 0.45 : 1),
                    lineWidth: 1.2
                )
        )
    }

    // MARK: - Live Log Drawer & Manual IPA Shortcut

    private var liveLogPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showFullLogs.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showFullLogs ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                    Text("Setup Activity")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                    if let last = state.setupLogs.last, !showFullLogs {
                        Text("— \(last)")
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)

            if showFullLogs || isStepRunning {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(state.setupLogs.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .textSelection(.enabled)
                                    .id(idx)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                    .frame(height: showFullLogs ? 140 : 78)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.38))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    )
                    .onChange(of: state.setupLogs.count) { _, newCount in
                        if newCount > 0 {
                            proxy.scrollTo(newCount - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private var manualIPAFooter: some View {
        HStack {
            Text("Already have a decrypted Minecraft .ipa? Only Step 1 is needed.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            Button {
                pickIPAFile()
            } label: {
                Label("Import .ipa File…", systemImage: "folder.badge.plus")
            }
            .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.metalCyan))
            .disabled(!status.cltInstalled || isStepRunning || state.isRunning)
        }
        .padding(.top, 4)
    }

    // MARK: - Components

    private func stepCard<Actions: View>(
        number: Int,
        title: String,
        subtitle: String,
        done: Bool,
        running: Bool,
        highlighted: Bool,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        GlassCard(padding: 14, cornerRadius: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(done ? Theme.emerald.opacity(0.22) : (highlighted ? Theme.metalCyan.opacity(0.22) : Color.white.opacity(0.07)))
                        .frame(width: 30, height: 30)
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.emerald)
                    } else if running {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("\(number)")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(highlighted ? Theme.metalCyan : .white.opacity(0.65))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.58))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)
                actions()
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(highlighted ? Theme.metalCyan.opacity(0.45) : Color.clear, lineWidth: 1.2)
        )
    }

    private func runningBadge(_ text: String, cancellable: Bool = false) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            if cancellable {
                Button("Cancel") {
                    state.cancelActiveSetupStep()
                }
                .buttonStyle(SecondaryGlassButtonStyle())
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

// MARK: - Admin Password Prompt Sheet

private struct AdminPasswordSheet: View {
    let title: String
    let explanation: String
    let actionTitle: String
    let onSubmit: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.emerald)
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }

            Text(explanation)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                Text("macOS Administrator Password")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if !password.isEmpty { onSubmit(password) }
                    }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle) {
                    onSubmit(password)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 420)
    }
}

// MARK: - Apple Account Sign-In Sheet

private struct AppleSignInSheet: View {
    let onSubmit: (_ appleID: String, _ password: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var appleID = ""
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.metalCyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign In to Your Apple Account")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Use the Apple Account that owns Minecraft for iOS.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Text("Sent directly to ipsw and stored in your macOS Keychain. Bedrock Native never saves or logs your Apple Account password. If Apple requests two-factor authentication, a 6-digit code popup will appear next.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apple Account (Email)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("name@example.com", text: $appleID)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Password")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    SecureField("Apple Account Password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if canSubmit { onSubmit(appleID.trimmingCharacters(in: .whitespaces), password) }
                        }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sign In") {
                    onSubmit(appleID.trimmingCharacters(in: .whitespaces), password)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 440)
    }

    private var canSubmit: Bool {
        !appleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }
}

// MARK: - 2FA Verification Code Sheet

private struct TwoFactorSheet: View {
    let prompt: String
    @Binding var code: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.emerald)
                Text("Apple Two-Factor Verification")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }

            Text(prompt)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("6-digit code", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .onSubmit {
                    if !code.trimmingCharacters(in: .whitespaces).isEmpty { onSubmit() }
                }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Verify", action: onSubmit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 380)
    }
}
