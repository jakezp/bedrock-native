import AppKit
import SwiftUI

struct WorldsView: View {
    @Bindable var state: AppState
    @State private var showingNewProfile = false
    @State private var newProfileName = ""

    @State private var showingAddServer = false
    @State private var editingServer: ExternalServer?
    @State private var serverToDelete: ExternalServer?

    private var worldsArt: NSImage? {
        AssetLoader.image(named: "worlds-art", ext: "png")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBanner
                quickFoldersBar
                serversSection
                worldsGridSection
            }
            .padding(24)
        }
        .onAppear {
            state.pingAllServers()
        }
        .sheet(isPresented: $showingNewProfile) {
            newProfileSheet
        }
        .sheet(isPresented: $showingAddServer) {
            ServerEditorSheet(
                title: "Add Bedrock Server",
                initialName: "",
                initialAddress: "",
                initialPort: 19132
            ) { name, address, port in
                state.addServer(name: name, address: address, port: port)
            }
        }
        .sheet(item: $editingServer) { server in
            ServerEditorSheet(
                title: "Edit Server",
                initialName: server.name,
                initialAddress: server.address,
                initialPort: server.port
            ) { name, address, port in
                var updated = server
                updated.name = name
                updated.address = address
                updated.port = port
                state.updateServer(updated)
            }
        }
        .alert("Remove \(serverToDelete?.name ?? "server")?", isPresented: Binding(
            get: { serverToDelete != nil },
            set: { if !$0 { serverToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { serverToDelete = nil }
            Button("Remove", role: .destructive) {
                if let srv = serverToDelete {
                    state.deleteServer(srv)
                }
                serverToDelete = nil
            }
        } message: {
            Text("This removes the server from external_servers.txt for this profile.")
        }
    }

    // MARK: - Header Banner

    private var headerBanner: some View {
        ZStack(alignment: .bottomLeading) {
            if let img = worldsArt {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(height: 150)
                    .clipped()
            } else {
                Theme.cardFill.frame(height: 150)
            }
            LinearGradient(
                colors: [Theme.canvas.opacity(0.25), Theme.canvas.opacity(0.94)],
                startPoint: .top,
                endPoint: .bottom
            )
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WORLDS, SERVERS & PROFILES")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.5)
                        .foregroundStyle(Theme.emerald)
                    Text("Profile: \(state.settings.selectedProfile == "poc" ? "Default (poc)" : state.settings.selectedProfile)")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(state.servers.count) server\(state.servers.count == 1 ? "" : "s") · \(state.worlds.count) saved world\(state.worlds.count == 1 ? "" : "s")")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.70))
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        showingAddServer = true
                    } label: {
                        Label("Add Server", systemImage: "server.rack")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))

                    Menu {
                        ForEach(state.profiles) { profile in
                            Button {
                                state.selectProfile(profile.name)
                            } label: {
                                Text("\(profile.displayName) (\(profile.worldCount) worlds)")
                            }
                        }
                    } label: {
                        Label("Switch Profile", systemImage: "person.2.fill")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .disabled(state.isRunning)

                    Button {
                        newProfileName = ""
                        showingNewProfile = true
                    } label: {
                        Label("New Profile", systemImage: "plus")
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
            .padding(20)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }

    // MARK: - Quick Folders

    private var quickFoldersBar: some View {
        let mojang = LauncherPaths.mojangDataDir(for: state.settings.selectedProfile)
        let home = LauncherPaths.profileHome(state.settings.selectedProfile)
        return HStack(spacing: 10) {
            folderChip("Worlds Folder", icon: "globe.americas.fill", url: LauncherPaths.worldsDir(for: state.settings.selectedProfile))
            folderChip("Resource Packs", icon: "paintbrush.fill", url: mojang.appendingPathComponent("resource_packs"))
            folderChip("Behavior Packs", icon: "puzzlepiece.extension.fill", url: mojang.appendingPathComponent("behavior_packs"))
            folderChip("Profile Home", icon: "folder.fill", url: home)
        }
    }

    private func folderChip(_ title: String, icon: String, url: URL) -> some View {
        Button {
            state.revealInFinder(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(Theme.metalCyan)
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10))
                    .opacity(0.5)
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.cardFill.opacity(0.85))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - My Servers Section

    private var serversSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MY SERVERS")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.55))

                Text("Synced to Play → Servers (external_servers.txt)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.38))

                Spacer()

                if !state.servers.isEmpty {
                    Button {
                        state.pingAllServers()
                    } label: {
                        Label("Ping All", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.metalCyan)
                    .padding(.trailing, 8)
                }

                Button {
                    showingAddServer = true
                } label: {
                    Label("Add Server", systemImage: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.emerald)
            }

            if state.servers.isEmpty {
                GlassCard(padding: 24) {
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.metalCyan.opacity(0.14))
                                .frame(width: 44, height: 44)
                            Image(systemName: "server.rack")
                                .font(.system(size: 19))
                                .foregroundStyle(Theme.metalCyan)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No Custom Servers Added Yet")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("Add your Bedrock servers here so they appear automatically inside Minecraft's Servers tab — with live status & latency checks.")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.60))
                        }
                        Spacer()
                        Button {
                            showingAddServer = true
                        } label: {
                            Label("Add Server", systemImage: "plus")
                        }
                        .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(state.servers) { server in
                        serverCard(server)
                    }
                }
            }
        }
    }

    private func serverCard(_ server: ExternalServer) -> some View {
        let ping = state.serverPings[server.id]
        let isPinging = state.pingingServerIDs.contains(server.id)

        return GlassCard(padding: 15, cornerRadius: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill((ping?.online == true ? Theme.emerald : Theme.metalCyan).opacity(0.15))
                            .frame(width: 38, height: 38)
                        Image(systemName: "server.rack")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(ping?.online == true ? Theme.emerald : Theme.metalCyan)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(server.name)
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer()
                            serverStatusBadge(ping: ping, isPinging: isPinging)
                        }

                        Text(server.displayEndpoint)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.62))
                            .textSelection(.enabled)
                    }
                }

                if let ping, ping.online {
                    HStack(spacing: 10) {
                        if let online = ping.playersOnline, let maxP = ping.playersMax {
                            Label("\(online)/\(maxP)", systemImage: "person.2.fill")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.emerald)
                        }
                        if let ver = ping.version {
                            Text("v\(ver)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.metalCyan)
                        }
                        if let motd = ping.motd {
                            Text(motd)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                    }
                }

                HStack(spacing: 6) {
                    Button {
                        state.pingServer(server)
                    } label: {
                        Label("Ping", systemImage: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.metalCyan))
                    .disabled(isPinging)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(server.displayEndpoint, forType: .string)
                        state.showToast(.info, "Copied \(server.displayEndpoint)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .help("Copy server address")

                    Button {
                        editingServer = server
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .help("Edit server")

                    Spacer()

                    Button {
                        serverToDelete = server
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.coral))
                    .help("Remove server")
                }
            }
        }
    }

    @ViewBuilder
    private func serverStatusBadge(ping: ServerPingResult?, isPinging: Bool) -> some View {
        if isPinging {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Ping…")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
        } else if let ping {
            if ping.online {
                StatusPill(text: "\(ping.latencyMs ?? 1) ms", color: Theme.emerald)
            } else {
                StatusPill(text: "OFFLINE", color: Theme.coral)
            }
        } else {
            EmptyView()
        }
    }

    // MARK: - Saved Worlds Section

    private var worldsGridSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SAVED WORLDS")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.55))

            if state.worlds.isEmpty {
                GlassCard(padding: 28) {
                    VStack(spacing: 8) {
                        Image(systemName: "globe.badge.chevron.backward")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.emerald.opacity(0.7))
                        Text("No Saved Worlds Yet")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Launch Minecraft and create a world, or drop existing world folders into minecraftWorlds/.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.60))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(state.worlds) { world in
                        worldCard(world)
                    }
                }
            }
        }
    }

    private func worldCard(_ world: MinecraftWorld) -> some View {
        GlassCard(padding: 14, cornerRadius: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Group {
                        if let iconURL = world.iconURL, let img = NSImage(contentsOf: iconURL) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                Theme.cardElevated
                                Image(systemName: "cube.transparent.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(Theme.emerald)
                            }
                        }
                    }
                    .frame(width: 84, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(world.name)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(world.formattedSize) · Updated \(world.lastModified.formatted(.relative(presentation: .named)))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button {
                        state.exportWorld(world)
                    } label: {
                        Label("Export .mcworld", systemImage: "square.and.arrow.up")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle(tint: Theme.emerald))

                    Button {
                        state.revealInFinder(world.folderURL)
                    } label: {
                        Label("Finder", systemImage: "folder")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
        }
    }

    // MARK: - New Profile Sheet

    private var newProfileSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create Profile")
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text("Each profile keeps its own worlds, servers, resource packs, settings, and Keychain store.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            TextField("Profile name (e.g. survival, testing)", text: $newProfileName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { showingNewProfile = false }
                Button("Create") {
                    state.createProfile(newProfileName)
                    showingNewProfile = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 380)
    }
}

// MARK: - Add / Edit Server Sheet

private struct ServerEditorSheet: View {
    let title: String
    @State private var name: String
    @State private var address: String
    @State private var portText: String
    @State private var testPing: ServerPingResult?
    @State private var testing = false

    let onSave: (String, String, Int) -> Void
    @Environment(\.dismiss) private var dismiss

    init(title: String, initialName: String, initialAddress: String, initialPort: Int, onSave: @escaping (String, String, Int) -> Void) {
        self.title = title
        _name = State(initialValue: initialName)
        _address = State(initialValue: initialAddress)
        _portText = State(initialValue: String(initialPort))
        self.onSave = onSave
    }

    private var parsedEndpoint: (host: String, port: Int) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // Convenience: if user pasted "play.example.com:19133" into address field
        if let lastColon = trimmed.lastIndex(of: ":"),
           !trimmed.contains("]"),
           trimmed.firstIndex(of: ":") == lastColon,
           let embeddedPort = Int(trimmed[trimmed.index(after: lastColon)...]),
           (1...65535).contains(embeddedPort) {
            return (String(trimmed[..<lastColon]), embeddedPort)
        }
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 19132
        return (trimmed, min(max(port, 1), 65535))
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !parsedEndpoint.host.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Server Name")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Home SMP, CubeCraft, Hive", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Server Address")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("e.g. play.example.net or 192.168.1.20", text: $address)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Port")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("19132", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 82)
                    }
                }
            }

            // Live Test Connection Result
            HStack(spacing: 10) {
                Button {
                    runTestPing()
                } label: {
                    if testing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Pinging…")
                        }
                    } else {
                        Label("Test Connection", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                .disabled(parsedEndpoint.host.isEmpty || testing)

                if let ping = testPing {
                    if ping.online {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.emerald)
                            Text("Online · \(ping.latencyMs ?? 1) ms")
                                .font(.system(size: 12, weight: .semibold))
                            if let online = ping.playersOnline, let maxP = ping.playersMax {
                                Text("(\(online)/\(maxP))")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.coral)
                            Text("No Bedrock UDP response")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }

            Divider()

            HStack {
                Text("Saved directly to external_servers.txt")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save Server") {
                    let ep = parsedEndpoint
                    onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), ep.host, ep.port)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func runTestPing() {
        let ep = parsedEndpoint
        testing = true
        testPing = nil
        let manager = ServerManager()
        Task.detached(priority: .userInitiated) {
            let result = manager.ping(address: ep.host, port: ep.port)
            await MainActor.run {
                self.testing = false
                self.testPing = result
            }
        }
    }
}
