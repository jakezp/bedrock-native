import AppKit
import Foundation
import Observation

enum NavigationSection: String, CaseIterable, Identifiable {
    case play = "Play"
    case worlds = "Worlds & Servers"
    case versions = "Versions"
    case performance = "Settings"
    case console = "Live Console"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .play: return "play.circle.fill"
        case .worlds: return "globe.americas.fill"
        case .versions: return "shippingbox.fill"
        case .performance: return "gearshape.fill"
        case .console: return "terminal.fill"
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    enum Kind { case info, success, warning, error }
    let id = UUID()
    let kind: Kind
    let title: String
    let detail: String?
}

@MainActor
@Observable
final class AppState {
    var selectedSection: NavigationSection = .play
    var settings: LauncherSettings = LauncherSettings.load()
    var systemInfo: SystemSnapshot = SystemSnapshot.current()

    var builds: [InstalledBuild] = []
    var runtimeInfo: RuntimeInfo?
    var ipswStatus: IpswStatus = IpswStatus(binaryPath: nil, version: nil, authorized: false, signedIn: false)
    var setupStatus: SetupStatus = .empty
    var showSetupWizard: Bool = false
    var activeSetupStep: SetupStepID?
    var setupLogs: [String] = []
    var setupError: String?
    var setupErrorNeedsAppStore: Bool = false
    var pending2FAPrompt: String?
    var profiles: [GameProfile] = []
    var worlds: [MinecraftWorld] = []
    var servers: [ExternalServer] = []
    var serverPings: [UUID: ServerPingResult] = [:]
    var pingingServerIDs: Set<UUID> = []

    var runState: GameRunState = .idle
    var telemetry: ProcessTelemetry?
    var buildProgress: BuildProgress?

    var gameLogLines: [LogLine] = []
    var runtimeLogLines: [LogLine] = []
    var toast: ToastMessage?

    private let processController = GameProcessController()
    private let logStreamer = LiveLogStreamer()
    private let buildManager = BuildManager()
    private let setupManager = SetupManager()
    private let profileManager = ProfileAndWorldsManager()
    private let serverManager = ServerManager()
    private var twoFAContinuation: CheckedContinuation<String?, Never>?
    private var cltPollTask: Task<Void, Never>?
    private var activePTYRunner: PTYRunner?
    private var monitorTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var monitorActivity: NSObjectProtocol?
    private var gameHadWindow = false
    private var windowClosedTicks = 0
    private var terminatingClosedGame = false

    var activeBuild: InstalledBuild? {
        if let selected = settings.selectedVersion,
           let match = builds.first(where: { $0.version == selected }) {
            return match
        }
        return builds.first
    }

    var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    var isBusy: Bool {
        if buildProgress != nil { return true }
        switch runState {
        case .launching, .stopping: return true
        default: return false
        }
    }

    init() {
        refreshAll()
        attachExistingProcessIfNeeded()
        startMonitorLoop()
    }

    func refreshAll() {
        systemInfo = SystemSnapshot.current()
        builds = buildManager.listBuilds()
        runtimeInfo = buildManager.inspectRuntime()
        profiles = profileManager.listProfiles()
        worlds = profileManager.listWorlds(for: settings.selectedProfile)
        servers = serverManager.loadServers(for: settings.selectedProfile)
        if settings.selectedVersion == nil, let latest = builds.first?.version {
            settings.selectedVersion = latest
        }
        Task.detached { [buildManager, setupManager] in
            let status = buildManager.inspectIpswStatus()
            let setup = setupManager.inspectStatus()
            await MainActor.run {
                self.ipswStatus = status
                self.setupStatus = setup
            }
        }
        pollLogs()
    }

    func updateSettings(_ mutate: (inout LauncherSettings) -> Void) {
        mutate(&settings)
        settings.save()
        worlds = profileManager.listWorlds(for: settings.selectedProfile)
        servers = serverManager.loadServers(for: settings.selectedProfile)
    }

    func selectProfile(_ name: String) {
        guard settings.selectedProfile != name else { return }
        updateSettings { $0.selectedProfile = name }
        serverPings.removeAll()
        logStreamer.reset()
        gameLogLines = []
        runtimeLogLines = []
        attachExistingProcessIfNeeded()
        pollLogs()
    }

    // MARK: - External Servers (external_servers.txt)

    func addServer(name: String, address: String, port: Int) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedAddr.isEmpty else { return }
        let entry = ExternalServer(name: trimmedName, address: trimmedAddr, port: port)
        servers.append(entry)
        persistServers(message: "Added \(trimmedName)", detail: isRunning ? "Restart Minecraft to see it in-game." : "Ready in Minecraft's Servers tab.")
        pingServer(entry)
    }

    func updateServer(_ updated: ExternalServer) {
        guard let idx = servers.firstIndex(where: { $0.id == updated.id }) else { return }
        servers[idx] = updated
        persistServers(message: "Updated \(updated.name)", detail: isRunning ? "Restart Minecraft to reload servers." : "Synced to external_servers.txt.")
        pingServer(updated)
    }

    func deleteServer(_ server: ExternalServer) {
        servers.removeAll { $0.id == server.id }
        serverPings.removeValue(forKey: server.id)
        persistServers(message: "Removed \(server.name)", detail: nil)
    }

    func pingServer(_ server: ExternalServer) {
        guard !pingingServerIDs.contains(server.id) else { return }
        pingingServerIDs.insert(server.id)
        let addr = server.address
        let port = server.port
        let id = server.id
        Task.detached(priority: .utility) { [serverManager] in
            let result = serverManager.ping(address: addr, port: port)
            await MainActor.run {
                self.pingingServerIDs.remove(id)
                self.serverPings[id] = result
            }
        }
    }

    func pingAllServers() {
        for server in servers {
            pingServer(server)
        }
    }

    private func persistServers(message: String, detail: String?) {
        do {
            try serverManager.saveServers(servers, for: settings.selectedProfile)
            showToast(.success, message, detail: detail)
        } catch {
            showToast(.error, "Could not save servers", detail: error.localizedDescription)
        }
    }

    func createProfile(_ name: String) {
        do {
            let created = try profileManager.createProfile(named: name)
            profiles = profileManager.listProfiles()
            selectProfile(created)
            showToast(.success, "Profile created", detail: created)
        } catch {
            showToast(.error, "Could not create profile", detail: error.localizedDescription)
        }
    }

    // MARK: - Game Lifecycle

    func launchGame() {
        guard !isRunning, !isBusy else { return }
        guard let build = activeBuild else {
            showToast(.warning, "No Minecraft build installed", detail: "Import or download an iOS IPA in Versions.")
            selectedSection = .versions
            return
        }
        guard runtimeInfo != nil else {
            showToast(.error, "PearRuntime missing", detail: "libPearRuntime.dylib was not found in Application Support.")
            return
        }

        let version = build.version
        let profile = settings.selectedProfile
        let currentSettings = settings
        runState = .launching(version: version)

        Task {
            do {
                let appURL: URL
                if let existing = build.preparedAppURL, build.isPreparedUpToDate {
                    appURL = existing
                } else {
                    appURL = try await Task.detached(priority: .userInitiated) { [buildManager] in
                        try buildManager.prepareExistingBuild(version: version) { progress in
                            Task { @MainActor in
                                self.buildProgress = progress
                            }
                        }
                    }.value
                    self.buildProgress = nil
                    self.builds = self.buildManager.listBuilds()
                }

                self.logStreamer.reset()
                let pid = try self.processController.launch(
                    appBundle: appURL,
                    version: version,
                    profile: profile,
                    settings: currentSettings
                )
                let started = Date()
                self.gameHadWindow = false
                self.windowClosedTicks = 0
                self.terminatingClosedGame = false
                self.runState = .running(version: version, pid: pid, startedAt: started)
                self.beginMonitoringActivity()
                self.showToast(.success, "Minecraft \(version) launched", detail: "Native Metal · PID \(pid)")

                // Immediately react when Minecraft exits (reaps process & restores launcher to front)
                self.processController.watchExit(pid: pid) { [weak self] in
                    self?.handleGameExited(expectedPID: pid)
                }

                // Wait until Minecraft's window appears, hand foreground focus cleanly to it, then hide launcher
                Task {
                    await self.handoffFocusToLaunchedGame(pid: pid)
                }

                // Give the app a brief moment to appear, then refresh logs
                try? await Task.sleep(for: .milliseconds(700))
                self.pollLogs()
            } catch {
                self.buildProgress = nil
                self.runState = .idle
                self.showToast(.error, "Launch failed", detail: error.localizedDescription)
            }
        }
    }

    func focusGame() {
        guard case .running(_, let pid, _) = runState else { return }
        processController.focus(pid: pid)
    }

    private func handoffFocusToLaunchedGame(pid: pid_t) async {
        // Stay active briefly while Minecraft creates its window so macOS honors yieldActivation(to:).
        // Do NOT hide or minimize the launcher so Cmd+Tab / Alt-Tab always reaches it immediately.
        for _ in 0..<40 {
            if !processController.isAlive(pid) { return }
            if let app = NSRunningApplication(processIdentifier: pid),
               processController.hasVisibleWindow(pid: pid) {
                gameHadWindow = true
                if NSApp.isActive {
                    NSApp.yieldActivation(to: app)
                }
                app.unhide()
                app.activate(options: [.activateAllWindows])
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        if let app = NSRunningApplication(processIdentifier: pid) {
            if NSApp.isActive { NSApp.yieldActivation(to: app) }
            app.unhide()
            app.activate(options: [.activateAllWindows])
        }
    }

    private func handleGameExited(expectedPID: pid_t) {
        guard case .running(_, let currentPID, _) = runState, currentPID == expectedPID else { return }
        try? FileManager.default.removeItem(at: LauncherPaths.pidFile(for: settings.selectedProfile))
        processController.resetSampling()
        gameHadWindow = false
        windowClosedTicks = 0
        terminatingClosedGame = false
        telemetry = nil
        runState = .idle
        endMonitoringActivity()
        worlds = profileManager.listWorlds(for: settings.selectedProfile)
        restoreLauncherWindow()
        pollLogs()
    }

    private func beginMonitoringActivity() {
        guard monitorActivity == nil else { return }
        monitorActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Monitoring running Minecraft process"
        )
    }

    private func endMonitoringActivity() {
        if let token = monitorActivity {
            ProcessInfo.processInfo.endActivity(token)
            monitorActivity = nil
        }
    }

    private func restoreLauncherWindow() {
        NSApp.unhide(nil)
        for window in NSApp.windows where window.styleMask.contains(.titled) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        if Bundle.main.bundleURL.pathExtension == "app" {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
        }
    }

    func stopGame(force: Bool = false) {
        guard case .running(let version, let pid, _) = runState else { return }
        runState = .stopping(version: version, pid: pid)
        let profile = settings.selectedProfile

        Task {
            if force {
                await processController.forceStop(pid: pid, profile: profile)
                showToast(.info, "Force-quit Minecraft", detail: "PID \(pid) terminated cleanly.")
            } else {
                let exited = await processController.stopGracefully(pid: pid, profile: profile)
                if exited {
                    showToast(.info, "Minecraft closed", detail: "Process exited cleanly.")
                } else {
                    showToast(.warning, "Minecraft did not respond", detail: "Try Force Quit.")
                }
            }
            telemetry = nil
            runState = .idle
            endMonitoringActivity()
            worlds = profileManager.listWorlds(for: profile)
            restoreLauncherWindow()
            pollLogs()
        }
    }

    // MARK: - Build Management (Pure Swift)

    func importIPA(url: URL) {
        guard !isRunning else {
            showToast(.warning, "Stop Minecraft first", detail: "Close the running game before importing a build.")
            return
        }
        guard !isBusy else { return }
        buildProgress = BuildProgress(stage: "Starting import", detail: url.lastPathComponent, fraction: 0.05)

        Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) { [buildManager] in
                    try buildManager.importAndPrepareIPA(from: url) { progress in
                        Task { @MainActor in
                            self.buildProgress = progress
                        }
                    }
                }.value
                self.buildProgress = nil
                self.builds = self.buildManager.listBuilds()
                self.updateSettings { $0.selectedVersion = imported.version }
                self.showToast(.success, "Imported Minecraft \(imported.version)", detail: "Prepared for Mac Catalyst + Metal.")
            } catch {
                self.buildProgress = nil
                self.showToast(.error, "IPA import failed", detail: error.localizedDescription)
            }
        }
    }

    func reprepareBuild(_ build: InstalledBuild) {
        guard !isRunning, !isBusy else { return }
        buildProgress = BuildProgress(stage: "Preparing", detail: "Minecraft \(build.version)…", fraction: 0.1)
        Task {
            do {
                _ = try await Task.detached(priority: .userInitiated) { [buildManager] in
                    try buildManager.prepareExistingBuild(version: build.version) { progress in
                        Task { @MainActor in
                            self.buildProgress = progress
                        }
                    }
                }.value
                self.buildProgress = nil
                self.builds = self.buildManager.listBuilds()
                self.showToast(.success, "Prepared Minecraft \(build.version)", detail: "Catalyst bundle rebuilt and verified.")
            } catch {
                self.buildProgress = nil
                self.showToast(.error, "Prepare failed", detail: error.localizedDescription)
            }
        }
    }

    func acquireLatestFromAppStore() {
        guard !isRunning, !isBusy else { return }
        guard setupStatus.isReadyForAppStore else {
            showSetupWizard = true
            return
        }
        buildProgress = BuildProgress(stage: "Connecting to App Store", detail: "Starting FairPlay download…", fraction: 0.02)
        setupError = nil
        setupErrorNeedsAppStore = false
        Task {
            do {
                let installed = try await Task.detached(priority: .userInitiated) { [buildManager] in
                    try buildManager.acquireFromAppStore { progress in
                        Task { @MainActor in
                            self.buildProgress = progress
                        }
                    }
                }.value
                self.buildProgress = nil
                self.builds = self.buildManager.listBuilds()
                self.updateSettings { $0.selectedVersion = installed.version }
                self.showToast(.success, "Downloaded Minecraft \(installed.version)", detail: "Decrypted & prepared for Metal.")
            } catch {
                self.buildProgress = nil
                self.setupError = error.localizedDescription
                self.showToast(.error, "App Store download failed", detail: error.localizedDescription)
            }
        }
    }

    // MARK: - Guided Setup Wizard Actions

    func refreshSetupStatus() {
        Task.detached { [buildManager, setupManager] in
            let status = buildManager.inspectIpswStatus()
            let setup = setupManager.inspectStatus()
            await MainActor.run {
                self.ipswStatus = status
                self.setupStatus = setup
            }
        }
    }

    private func appendSetupLog(_ line: String) {
        if setupLogs.last == line { return }
        setupLogs.append(line)
        if setupLogs.count > 250 {
            setupLogs.removeFirst(setupLogs.count - 250)
        }
    }

    func cancelActiveSetupStep() {
        cltPollTask?.cancel()
        cltPollTask = nil
        if let runner = activePTYRunner {
            runner.cancel()
            activePTYRunner = nil
        }
        if pending2FAPrompt != nil {
            cancel2FACode()
        }
        if activeSetupStep != nil {
            activeSetupStep = nil
            appendSetupLog("Cancelled.")
        }
        refreshSetupStatus()
    }

    func runInstallCLT() {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .clt
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Requesting Apple's Xcode Command Line Tools installer…"]

        Task {
            do {
                try await Task.detached { [setupManager] in
                    try setupManager.triggerCLTInstall()
                }.value
                appendSetupLog("Waiting for installation to finish in macOS's popup window…")

                cltPollTask?.cancel()
                cltPollTask = Task {
                    for _ in 0..<600 {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if Task.isCancelled { return }
                        let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                        if fresh.cltInstalled {
                            self.setupStatus = fresh
                            self.activeSetupStep = nil
                            self.appendSetupLog("Xcode Command Line Tools are installed.")
                            self.showToast(.success, "Command Line Tools installed")
                            return
                        }
                    }
                    self.activeSetupStep = nil
                    self.setupError = "Timed out waiting for Command Line Tools. Click Refresh once macOS finishes installing."
                }
            } catch {
                activeSetupStep = nil
                setupError = error.localizedDescription
            }
        }
    }

    func cancelWaitingForCLT() {
        cltPollTask?.cancel()
        cltPollTask = nil
        if activeSetupStep == .clt {
            activeSetupStep = nil
        }
        refreshSetupStatus()
    }

    func runInstallHomebrew(adminPassword: String) {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .homebrew
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Verifying administrator password…"]

        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [setupManager] in
                    try setupManager.installHomebrew(adminPassword: adminPassword) { line in
                        Task { @MainActor in self.appendSetupLog(line) }
                    }
                }.value
                let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                self.setupStatus = fresh
                self.activeSetupStep = nil
                self.appendSetupLog("Homebrew installed successfully.")
                self.showToast(.success, "Homebrew installed")
            } catch {
                self.activeSetupStep = nil
                self.setupError = error.localizedDescription
            }
        }
    }

    func runInstallIpsw() {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .ipsw
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Installing blacktop/tap/ipsw via Homebrew…"]

        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [setupManager] in
                    try setupManager.installIpsw { line in
                        Task { @MainActor in self.appendSetupLog(line) }
                    }
                }.value
                let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                self.setupStatus = fresh
                self.ipswStatus = self.buildManager.inspectIpswStatus()
                self.activeSetupStep = nil
                self.appendSetupLog("blacktop/tap/ipsw is ready.")
                self.showToast(.success, "ipsw installed")
            } catch {
                self.activeSetupStep = nil
                self.setupError = error.localizedDescription
            }
        }
    }

    func runPrepareMac() {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .prepareMac
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Preparing this Mac for App Store IPA downloads…"]

        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [setupManager] in
                    try setupManager.prepareMacForIPA { line in
                        Task { @MainActor in self.appendSetupLog(line) }
                    }
                }.value
                let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                self.setupStatus = fresh
                self.activeSetupStep = nil
                self.appendSetupLog("Mac support files downloaded and registered.")
                self.showToast(.success, "Mac prepared for App Store downloads")
            } catch {
                self.activeSetupStep = nil
                self.setupError = error.localizedDescription
            }
        }
    }

    func runExportFairPlayAuth(adminPassword: String) {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .fairplayAuth
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Verifying administrator password…"]

        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [setupManager] in
                    try setupManager.exportFairPlayAuth(
                        adminPassword: adminPassword,
                        onRunnerReady: { runner in
                            Task { @MainActor in self.activePTYRunner = runner }
                        },
                        onLog: { line in
                            Task { @MainActor in self.appendSetupLog(line) }
                        }
                    )
                }.value
                let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                self.activePTYRunner = nil
                self.setupStatus = fresh
                self.ipswStatus = self.buildManager.inspectIpswStatus()
                self.activeSetupStep = nil
                self.appendSetupLog("Local FairPlay authorization exported.")
                self.showToast(.success, "FairPlay authorization exported")
            } catch let err as SetupError {
                self.activePTYRunner = nil
                self.activeSetupStep = nil
                if case .cancelled = err {
                    self.appendSetupLog("Cancelled.")
                } else {
                    self.setupError = err.localizedDescription
                    if case .missingAppStoreDownload = err {
                        self.setupErrorNeedsAppStore = true
                    }
                }
            } catch {
                self.activePTYRunner = nil
                self.activeSetupStep = nil
                self.setupError = error.localizedDescription
            }
        }
    }

    func runAppleSignIn(appleID: String, password: String) {
        guard activeSetupStep == nil else { return }
        activeSetupStep = .appleSignIn
        setupError = nil
        setupErrorNeedsAppStore = false
        setupLogs = ["Starting Apple Account sign-in…"]

        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [setupManager] in
                    try setupManager.signInToAppleAccount(
                        appleID: appleID,
                        password: password,
                        onRunnerReady: { runner in
                            Task { @MainActor in self.activePTYRunner = runner }
                        },
                        onLog: { line in
                            Task { @MainActor in self.appendSetupLog(line) }
                        },
                        onNeed2FACode: { prompt in
                            await self.request2FACodeFromUI(prompt: prompt)
                        }
                    )
                }.value
                let fresh = await Task.detached { [setupManager] in setupManager.inspectStatus() }.value
                self.activePTYRunner = nil
                self.setupStatus = fresh
                self.ipswStatus = self.buildManager.inspectIpswStatus()
                self.activeSetupStep = nil
                self.pending2FAPrompt = nil
                self.appendSetupLog("Signed in to Apple Account (saved in macOS Keychain by ipsw).")
                self.showToast(.success, "Signed in to Apple Account")
            } catch {
                self.activePTYRunner = nil
                self.activeSetupStep = nil
                self.pending2FAPrompt = nil
                if case SetupError.cancelled = error {
                    self.appendSetupLog("Sign-in cancelled.")
                } else {
                    self.setupError = error.localizedDescription
                }
            }
        }
    }

    private func request2FACodeFromUI(prompt: String) async -> String? {
        await withCheckedContinuation { continuation in
            self.twoFAContinuation = continuation
            self.pending2FAPrompt = prompt
        }
    }

    func submit2FACode(_ code: String) {
        pending2FAPrompt = nil
        let cont = twoFAContinuation
        twoFAContinuation = nil
        cont?.resume(returning: code)
    }

    func cancel2FACode() {
        pending2FAPrompt = nil
        let cont = twoFAContinuation
        twoFAContinuation = nil
        cont?.resume(returning: nil)
    }

    func deleteBuild(_ build: InstalledBuild) {
        guard !isRunning else {
            showToast(.warning, "Close Minecraft first", detail: "Stop the running game before removing builds.")
            return
        }
        do {
            let freed = try buildManager.deleteBuild(version: build.version)
            builds = buildManager.listBuilds()
            if settings.selectedVersion == build.version {
                updateSettings { $0.selectedVersion = builds.first?.version }
            }
            let mb = ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)
            showToast(.info, "Removed Minecraft \(build.version)", detail: "Freed \(mb). Your worlds are untouched.")
        } catch {
            showToast(.error, "Could not delete build", detail: error.localizedDescription)
        }
    }

    func exportWorld(_ world: MinecraftWorld) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(world.name).mcworld"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [profileManager] in
                    try profileManager.exportWorld(world, to: dest)
                }.value
                showToast(.success, "Exported \(world.name)", detail: dest.lastPathComponent)
            } catch {
                showToast(.error, "Export failed", detail: error.localizedDescription)
            }
        }
    }

    func revealInFinder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func showToast(_ kind: ToastMessage.Kind, _ title: String, detail: String? = nil) {
        toastTask?.cancel()
        toast = ToastMessage(kind: kind, title: title, detail: detail)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }

    // MARK: - Background Monitor

    private func attachExistingProcessIfNeeded() {
        if let existing = processController.detectRunningProcess(profile: settings.selectedProfile) {
            let ver = existing.version ?? activeBuild?.version ?? "iOS"
            runState = .running(version: ver, pid: existing.pid, startedAt: Date())
            beginMonitoringActivity()
            let pid = existing.pid
            processController.watchExit(pid: pid) { [weak self] in
                self?.handleGameExited(expectedPID: pid)
            }
        } else if case .running = runState {
            runState = .idle
            endMonitoringActivity()
            telemetry = nil
        }
    }

    private func startMonitorLoop() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalMs = (self?.isRunning == true) ? 500 : 1000
                try? await Task.sleep(for: .milliseconds(intervalMs))
                guard let self else { break }
                self.tickMonitor()
            }
        }
    }

    private func tickMonitor() {
        pollLogs()

        switch runState {
        case .running(_, let pid, let startedAt):
            if let sample = processController.sampleTelemetry(pid: pid, startedAt: startedAt, profile: settings.selectedProfile) {
                telemetry = sample

                // Detect red-X window close: Catalyst removes the UINSWindow immediately while leaving
                // the background process idling for ~35s. Once 0 normal windows remain (and app isn't hidden),
                // cleanly terminate it right away instead of waiting 35 seconds.
                let isHidden = NSRunningApplication(processIdentifier: pid)?.isHidden ?? false
                let winCount = processController.normalWindowCount(pid: pid)
                if winCount > 0 {
                    gameHadWindow = true
                    windowClosedTicks = 0
                } else if gameHadWindow && !isHidden && !terminatingClosedGame {
                    windowClosedTicks += 1
                    if windowClosedTicks >= 2 { // ~1.0s after red X (gives game plenty of time to save)
                        terminatingClosedGame = true
                        let profile = settings.selectedProfile
                        Task {
                            // First send terminate() (triggers BlockintoshCleanExit in 350ms), then SIGKILL fallback
                            if let app = NSRunningApplication(processIdentifier: pid) {
                                app.terminate()
                            }
                            try? await Task.sleep(for: .milliseconds(1200))
                            if self.processController.isAlive(pid) {
                                await self.processController.forceStop(pid: pid, profile: profile)
                            }
                            self.handleGameExited(expectedPID: pid)
                        }
                    }
                }

                // Auto-reap stuck shutdown ghost process if enabled
                if sample.isGhostSuspected && settings.autoReapGhostProcess && processController.ghostDuration() >= 2.5 {
                    Task {
                        await processController.forceStop(pid: pid, profile: settings.selectedProfile)
                        self.handleGameExited(expectedPID: pid)
                        self.showToast(.info, "Cleaned up stuck exit process", detail: "Minecraft closed cleanly and is ready to relaunch.")
                    }
                }
            } else {
                handleGameExited(expectedPID: pid)
            }
        case .idle:
            // Detect if launched externally
            if let existing = processController.detectRunningProcess(profile: settings.selectedProfile) {
                let ver = existing.version ?? activeBuild?.version ?? "iOS"
                let pid = existing.pid
                runState = .running(version: ver, pid: pid, startedAt: Date())
                beginMonitoringActivity()
                processController.watchExit(pid: pid) { [weak self] in
                    self?.handleGameExited(expectedPID: pid)
                }
            }
        default:
            break
        }
    }

    private func pollLogs() {
        if logStreamer.poll(profile: settings.selectedProfile) {
            gameLogLines = logStreamer.gameLines
            runtimeLogLines = logStreamer.runtimeLines
        }
    }
}
