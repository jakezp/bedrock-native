# Third-Party Notices & Acknowledgements

**Bedrock Native** (`github.com/jakezp/bedrock-native`) is free software licensed under the **GNU Affero General Public License, version 3 only (`AGPL-3.0-only`)**. See [LICENSE](LICENSE) for the full text.

This project stands on the shoulders of the open-source projects below. Their original licenses and copyright notices remain in effect.

---

## Included & Derived Open-Source Components

### 1. Blockintosh (`multision/BedrockOnMacOS`) — AGPL-3.0-only
- **Repository:** <https://github.com/multision/BedrockOnMacOS>
- **License:** GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)
- **Copyright:** Copyright (C) 2026 the Blockintosh contributors
- **How it is used:**
  - The Objective-C++ Mac Catalyst runtime shims in [`runtime-shims/`](runtime-shims/) originate from Blockintosh's `native/ios_runtime/` directory (`NoGLStubs.mm`, `BlockintoshDiagnostics.mm`, `BlockintoshEngineResize.mm`, `BlockintoshFramePacing.mm`, `BlockintoshNativeScale.mm`, `BlockintoshResizeRecovery.mm`, `BlockintoshInput.mm`, and `BlockintoshCleanExit.mm`).
  - `BlockintoshInput.mm` and `BlockintoshCleanExit.mm` have been modified (December 2026) to add virtual `GCMouse`/`GCKeyboard` AppKit `NSEvent` bridging for headless/Screen Sharing Macs, smooth scroll routing, fullscreen pointer grab, and sub-second clean exit on Mac Catalyst red-X close.
  - Because these shims are licensed under `AGPL-3.0-only`, this repository and its packaged binary releases are likewise distributed under `AGPL-3.0-only`, with full corresponding source code published publicly.
- **Trademarks:** **Bedrock Native** is an independent project and is not an official Blockintosh release or endorsed by the Blockintosh maintainers. Per Blockintosh's trademark policy, this project uses its own name, bundle identifier, and app icon.

### 2. PearRuntime (`denizomer10/PearRuntime`) — MIT
- **Repository:** <https://github.com/denizomer10/PearRuntime>
- **Pinned commit:** `f25e65e12f839556b0df04884e398695846a276a`
- **License:** MIT License — verbatim copy included in [`licenses/PearRuntime-MIT.txt`](licenses/PearRuntime-MIT.txt) and bundled inside every release app at `Contents/Resources/pearruntime/LICENSE.PearRuntime`
- **Copyright:** Copyright (c) 2026 PearSilicon contributors
- **How it is used:**
  - [`scripts/build-runtime.sh`](scripts/build-runtime.sh) fetches PearRuntime at the pinned commit and compiles its `core`, `input`, `graphics`, `graphics-metal`, `device`, `storage`, `services`, and `performance` modules (omitting its GL/ANGLE module, since Minecraft renders directly on Metal) together with `runtime-shims/*.mm` into `libPearRuntime.dylib` and `libcxxcompat.dylib`.
  - Release packages bundle these compiled dylibs under `Bedrock Native.app/Contents/Resources/pearruntime/`.

---

## External Tools (Not Bundled)

### 3. `ipsw` (`blacktop/ipsw`) — MIT
- **Repository:** <https://github.com/blacktop/ipsw>
- **How it is used:**
  - Not bundled or redistributed by this project.
  - Optionally installed on the user's Mac via Homebrew (`brew install blacktop/tap/ipsw`) so the launcher can download and FairPlay-decrypt the user's own legitimately purchased iOS copy of Minecraft directly from Apple's App Store.
  - Credentials stay inside `ipsw` and macOS Keychain; **Bedrock Native** never sees, stores, or logs Apple Account credentials.

---

## Trademarks & Game Content

- **Minecraft**, **Mojang**, **Xbox**, and **Microsoft** are trademarks of Mojang Synergies AB and Microsoft Corporation.
- **Apple**, **Mac**, **macOS**, **Apple Silicon**, **Metal**, and **Mac Catalyst** are trademarks of Apple Inc.
- **Bedrock Native** is an independent community project. It is **not** an official Minecraft product and is **not** approved by or associated with Mojang, Microsoft, or Apple.
- **No Minecraft game binaries, `.ipa` files, or copyrighted game assets** are distributed by this repository or its releases. You must supply your own legitimately purchased copy of Minecraft for iOS.
- Any in-game promotional artwork displayed in the launcher UI (`Resources/hero-art.webp`, `Resources/worlds-art.png`, `Resources/minecraft-block.png`) is used solely to identify the game, belongs to its respective rights holders, and is not covered by the AGPL license.
