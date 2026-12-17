# Bedrock Native

**Run Minecraft: Bedrock Edition natively on Apple Silicon Macs using Mac Catalyst & Metal — no Wine, no Rosetta, no FEX, no graphics translation, and zero Python at runtime.**

**Bedrock Native** is a lightweight, pure-Swift macOS launcher paired with a custom-compiled Mac Catalyst Metal runtime (`PearRuntime` + native macOS shims) that runs your own legitimate arm64 iOS copy of Minecraft directly on Apple Silicon GPUs at up to 120 Hz.

> **Important:** This project does **not** include or distribute Minecraft. You must own a legitimate copy of **Minecraft: Bedrock Edition** on the iOS App Store (linked to your Apple Account) or supply your own decrypted `.ipa`.

---

## Highlights

- **100% Native arm64 & Metal:** Runs the iOS arm64 binary natively via Mac Catalyst — direct Metal rendering with dramatically lower memory usage and CPU overhead than Wine/emulation stacks.
- **Pure SwiftUI macOS App (`Bedrock Native.app`):** Native sidebar + menu bar companion, `posix_spawn` process management, live RAM/CPU/thread telemetry, and real-time game & runtime console streaming.
- **Zero-Terminal Guided Setup Wizard:** Automatically checks for and installs Xcode Command Line Tools, Homebrew, `blacktop/tap/ipsw` (including tap trust & switching away from `homebrew-core`'s non-FairPlay build), Apple's FairPlay support files, local FairPlay authorization, and Apple Account sign-in with native macOS password & 2FA popups — all inside the app.
- **Self-Contained Releases:** Prebuilt GitHub releases bundle the compiled `libPearRuntime.dylib` and `libcxxcompat.dylib` inside the app — no Xcode project or Python environment required.
- **Native macOS Input & Window Polish:**
  - 1:1 native display scaling (overrides Catalyst's default 77% scaling for sharp pixels and lower GPU cost).
  - Uncapped / 120 Hz frame pacing with VSync toggle and FPS cap (60 / 90 / 120 / 144 / Unlimited).
  - Full mouse & keyboard support, including **virtual `GCMouse`/`GCKeyboard` bridging** for headless Macs, Screen Sharing, VNC, and software KVMs.
  - Smooth scroll wheel handling with optional scroll inversion, fullscreen pointer grab, and Ore UI resize recovery.
  - Sub-second clean exit when clicking the red **X** or pressing `⌘Q` (avoids Mac Catalyst's 35-second background idle hang and teardown crashes).
- **Worlds, Profiles & Servers:**
  - Multi-profile isolation (separate `Documents`, worlds, Keychain, and logs per profile).
  - Visual world browser with one-click `.mcworld` export.
  - **My Servers** manager that reads/writes Bedrock's `external_servers.txt` with live RakNet UDP server pings (latency, MOTD, version, player count).

---

## Requirements

| Requirement | Details |
|---|---|
| **Mac** | Apple Silicon (M1, M2, M3, M4, or newer — `arm64`) |
| **macOS** | macOS 15.0 (Sequoia) or later |
| **Command Line Tools** | Xcode Command Line Tools (`xcode-select --install`) — provides `vtool` & `codesign` for converting your `.ipa` to Mac Catalyst |
| **Minecraft** | A legitimately purchased copy of **Minecraft** on the iOS App Store (`com.mojang.minecraftpe`) |
| **Optional: `ipsw`** | [blacktop/ipsw](https://github.com/blacktop/ipsw) via Homebrew (`brew install blacktop/tap/ipsw`) for downloading & decrypting your owned `.ipa` directly from the App Store |

> **Intel Macs are not supported.** Mac Catalyst execution of iOS arm64 binaries requires Apple Silicon hardware.

---

## Getting Started

### Step 1: Install Bedrock Native

#### Option A — Download the Prebuilt Release (Easiest)

1. Download the latest **`BedrockNative-vX.Y.Z-macos-arm64.dmg`** (or `.zip`) from the [Releases](https://github.com/jakezp/bedrock-native/releases) page.
2. Open the `.dmg` and drag **Bedrock Native.app** into `/Applications`.
3. Because the release is ad-hoc signed (not notarized with a paid Apple Developer ID), remove the quarantine flag once before first launch:

```bash
xattr -cr "/Applications/Bedrock Native.app"
```

4. Launch **Bedrock Native** from `/Applications`.

#### Option B — Build Everything from Source

No full Xcode app or Python installation is required — just Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/jakezp/bedrock-native.git
cd bedrock-native

# Builds PearRuntime + runtime shims, compiles the SwiftUI app,
# bundles everything into Bedrock Native.app, and installs to /Applications
./build-app.sh
```

> Use `./build-app.sh --no-install` to build into `./dist/Bedrock Native.app` without copying to `/Applications`, or `./build-app.sh --rebuild-runtime` to force a fresh compile of `libPearRuntime.dylib`.

---

### Step 2: Run the Built-In Guided Setup Wizard

When you open **Bedrock Native** on a fresh Mac, click **Run Guided Setup** on the Play dashboard (or **Versions → Run Setup Wizard…**). The wizard detects what your Mac already has and walks you through each step with native popups — no Terminal commands needed:

1. **Xcode Command Line Tools** — triggers Apple's installer for `vtool` & `codesign` and continues automatically when ready.
2. **Homebrew** — installs Homebrew if not already present (prompts for your macOS admin password once via an ephemeral askpass helper; never stored or logged).
3. **App Store Downloader (`blacktop/tap/ipsw`)** — automatically taps, trusts, and installs `blacktop/tap/ipsw` (and replaces `homebrew-core`'s non-FairPlay `ipsw` if found).
4. **Prepare This Mac (~300 MB)** — downloads Apple's FairPlay support files and registers this Mac (`ipsw download ipa setup`).
5. **Export Local FairPlay Authorization** — exports your Mac's local FairPlay receipt (`ipsw macho export-auth`). Make sure you're signed in to the Mac App Store and have downloaded at least one free iPhone/iPad app once (the wizard includes an **Open App Store** shortcut if needed).
6. **Sign In to Your Apple Account** — signs in with the Apple Account that owns Minecraft for iOS (supports Apple's 6-digit 2FA verification popup right inside the launcher; credentials are passed directly to `ipsw` and saved in your macOS Keychain, never stored or logged by Bedrock Native).
7. **Download & Prepare Minecraft** — downloads, FairPlay-decrypts, converts all arm64 Mach-O binaries to Mac Catalyst, patches `Info.plist`, and ad-hoc signs Minecraft automatically.

> **Already have a decrypted `.ipa`?** You only need **Step 1** (Xcode Command Line Tools). Drag and drop your `.ipa` into **Versions → Import Decrypted .ipa** (or click **Import .ipa File…** at the bottom of the Setup Wizard).

<details>
<summary>Manual Terminal setup commands (optional, for power users)</summary>

```bash
xcode-select --install
brew tap blacktop/tap
brew trust --formula blacktop/tap/ipsw
brew install --formula blacktop/tap/ipsw
ipsw download ipa setup
ipsw macho export-auth
ipsw download ipa signin
```

</details>

---

### Step 3: Play!

1. Go to the **Play** tab and click **Play Minecraft** (or press `⌘⏎`).
2. Sign in with your Microsoft / Xbox account inside Minecraft if you want Realms, Marketplace, or online multiplayer.
3. Add LAN or external Bedrock servers from **Worlds & Servers → My Servers** (or inside Minecraft's Servers tab).
4. Close Minecraft anytime with the red **X** button, `⌘Q`, or **Stop** (`⌘.`) in the launcher — Bedrock Native returns to the foreground automatically.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌘⏎` | Play / Focus Minecraft |
| `⌘.` | Stop Minecraft |
| `⌥⌘.` | Force Quit Minecraft |
| `⌘R` | Refresh builds, worlds & servers |
| `⌘1` – `⌘5` | Switch tabs (Play, Worlds & Servers, Versions, Settings, Live Console) |

---

## Settings & Performance Tuning

Open **Settings** (`⌘4`) to customize launch options (changes apply on next launch):

- **Display & Performance:**
  - **VSync:** Lock frame delivery to display refresh rate or disable for lowest input latency.
  - **Frame Rate Limit:** `60`, `90`, `120`, `144` FPS, or `Unlimited`.
  - **1:1 Native Resolution:** Renders at your Mac's true pixel dimensions instead of Mac Catalyst's scaled iPad canvas (sharper visuals and lower GPU load).
- **Controls & Pointer:**
  - **Capture Pointer in Full Screen:** Keeps mouse look smoothly locked when playing in full screen.
  - **Invert Scroll Direction:** Matches or flips macOS natural scrolling for hotbar/menu scrolling.
- **Advanced (collapsible):**
  - Toggle individual runtime shims (`Live Window Resize`, `Resize Texture Recovery`, `Silence Key Beeps & Esc Exit`, `macOS System Cursor`, `Clean Exit`, `Auto-Clean Stuck Exit Process`, `Verbose Runtime Diagnostics`) or pass custom `KEY=VALUE` environment variables.

---

## How It Works (Architecture)

```text
Bedrock Native.app (Pure SwiftUI, arm64 macOS 15+)
├── Contents/MacOS/BedrockNativeLauncher
│   ├── BuildManager          # Pure Swift IPA inspection, vtool Catalyst rewrite, codesign, ipsw runner
│   ├── GameProcessController # posix_spawn (clean env + RLIMIT_NOFILE=65536), libproc telemetry, exit watcher
│   ├── ServerManager         # external_servers.txt parser/writer + RakNet UDP ping (0x01 -> 0x1C)
│   ├── ProfileAndWorlds      # Per-profile isolation + .mcworld archive exporter
│   └── LiveLogStreamer       # Real-time launch.log + pearruntime.log tailing
└── Contents/Resources/
    ├── pearruntime/
    │   ├── libPearRuntime.dylib   # PearRuntime (MIT) + runtime-shims/*.mm (AGPL-3.0)
    │   ├── libcxxcompat.dylib     # libc++ compatibility shim
    │   └── LICENSE.PearRuntime
    └── licenses/                  # AGPL-3.0 LICENSE, THIRD_PARTY_NOTICES.md, PearRuntime-MIT.txt
```

### Runtime Shims (`runtime-shims/`)

All runtime shims are compiled directly into `libPearRuntime.dylib` (`arm64-apple-ios15.0-macabi`) by [`scripts/build-runtime.sh`](scripts/build-runtime.sh):

| Shim | Env Flag (default `1`) | Purpose |
|---|---|---|
| [`BlockintoshNativeScale.mm`](runtime-shims/BlockintoshNativeScale.mm) | `BOM_NATIVE_SCALE` | Forces `UINSSceneView` scale factor to `1.0` instead of Catalyst's `0.77` scaling. |
| [`BlockintoshFramePacing.mm`](runtime-shims/BlockintoshFramePacing.mm) | `BOM_VSYNC`, `BOM_FRAME_LIMIT` | Overrides iOS's locked 60 Hz VSync with up to display refresh (e.g. 120 Hz) or custom frame caps. |
| [`BlockintoshInput.mm`](runtime-shims/BlockintoshInput.mm) | `BOM_QUIET_KEYS`, `BOM_SYSTEM_POINTER`, `BOM_FULLSCREEN_GRAB`, `BOM_INVERT_SCROLL` | Silences AppKit key beeps & Esc-leaves-fullscreen; bridges virtual `GCMouse`/`GCKeyboard` from `NSEvent` on headless/Screen Sharing Macs; fixes Minecraft's `GCMouse` scroll axis; locks pointer in windowed & fullscreen play. |
| [`BlockintoshKeepActive.mm`](runtime-shims/BlockintoshKeepActive.mm) | `BOM_KEEP_ACTIVE` | Keeps Minecraft active and connected to worlds, Realms, and multiplayer servers when another macOS window takes focus (while still unlocking the pointer and saving on red-X close). |
| [`BlockintoshCleanExit.mm`](runtime-shims/BlockintoshCleanExit.mm) | `BOM_CLEAN_EXIT` | Bypasses teardown exception hangs and Catalyst's 35-second red-X idle wait by exiting cleanly after saves flush (preserving `⌘Tab`, `⌘H`, yellow minimize, and resize recovery). |
| [`BlockintoshEngineResize.mm`](runtime-shims/BlockintoshEngineResize.mm) | `BOM_ENGINE_RESIZE` | Propagates live window size changes into Minecraft's engine renderer & UI layout. |
| [`BlockintoshResizeRecovery.mm`](runtime-shims/BlockintoshResizeRecovery.mm) | `BOM_RESIZE_RECOVERY` | Recovers Ore UI textures cleanly after window resize or fullscreen transitions. |
| [`BlockintoshDiagnostics.mm`](runtime-shims/BlockintoshDiagnostics.mm) | `BOM_DIAGNOSTICS` | Optional lifecycle & screen-metric logging to `pearruntime.log`. |
| [`NoGLStubs.mm`](runtime-shims/NoGLStubs.mm) | — | Stubs PearRuntime's unused OpenGL/ANGLE hooks since Minecraft renders natively on Metal. |

### Local Data Directory

All user data (prepared builds, worlds, profiles, logs, and settings) is stored outside the app bundle at:

```text
~/Library/Application Support/BedrockOnMacOS/
├── launcher-settings.json
└── ios/
    ├── ipas/<version>/Minecraft.ipa        # Your verified decrypted IPA
    ├── apps/<version>/Payload/minecraftpe.app
    ├── homes/<profile>/                    # Isolated HOME (Documents/games/com.mojang, Keychain, logs)
    └── runtime/f25e65e12f83/               # Optional local override if you run ./scripts/build-runtime.sh
```

> Keeping this layout makes your worlds, prepared builds, and settings compatible with Blockintosh's iOS backend if you have used it previously.

---

## Building a Release Package

To produce a signed `.app`, `.dmg`, `.zip`, and `SHA256SUMS.txt` under `./dist/`:

```bash
./build-app.sh --version 1.0.0 --rebuild-runtime --package --no-install
```

To rebuild only `libPearRuntime.dylib` into your local runtime cache (`~/Library/Application Support/BedrockOnMacOS/ios/runtime/f25e65e12f83`):

```bash
./scripts/build-runtime.sh
```

---

## Troubleshooting

- **"Bedrock Native is damaged and can't be opened" / Gatekeeper warning:**
  Run `xattr -cr "/Applications/Bedrock Native.app"` in Terminal. Release builds are ad-hoc signed so `DYLD_INSERT_LIBRARIES` and unsigned Catalyst payloads work without disabling SIP.
- **No mouse clicks or keyboard input over Screen Sharing / VNC / headless Mac:**
  This is handled automatically by `BlockintoshInput.mm`'s virtual `GCMouse`/`GCKeyboard` bridge. Make sure **Live Console → Runtime Log** shows `[Blockintosh][input]` attaching.
- **Cannot connect to a LAN Bedrock server:**
  Verify the server is reachable over **UDP** (Bedrock uses RakNet over UDP, typically port `19132`, not TCP). Use the **Ping** button in **Worlds & Servers → My Servers** to confirm UDP connectivity.
- **`ipsw` says FairPlay is unavailable:**
  Ensure you installed `ipsw` from `blacktop/tap/ipsw`, not `homebrew-core`:
  ```bash
  brew uninstall ipsw
  brew install blacktop/tap/ipsw
  ```

---

## Acknowledgements

This project would not exist without the work of the community:

- **[Blockintosh (`multision/BedrockOnMacOS`)](https://github.com/multision/BedrockOnMacOS)** — pioneered the Mac Catalyst + PearRuntime approach for Minecraft on macOS and authored the original `native/ios_runtime` shims (`AGPL-3.0-only`).
- **[PearRuntime (`denizomer10/PearRuntime`)](https://github.com/denizomer10/PearRuntime)** by PearSilicon contributors — the Objective-C++ Mac Catalyst runtime layer (`MIT`).
- **[`ipsw` (`blacktop/ipsw`)](https://github.com/blacktop/ipsw)** — Apple firmware & App Store IPA tooling (`MIT`).

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for complete copyright and license details.

---

## License & Legal

- **License:** [GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)](LICENSE).
  - The launcher and runtime shims are licensed under `AGPL-3.0-only` in compliance with the upstream `Blockintosh` runtime shims.
  - `PearRuntime` remains under the [MIT License](licenses/PearRuntime-MIT.txt).
- **Disclaimer:** **Bedrock Native** is an independent open-source project. It is **not** an official Minecraft product and is **not** approved by or associated with Mojang Synergies AB, Microsoft Corporation, Apple Inc., or the Blockintosh project. All trademarks belong to their respective owners.
