#!/bin/zsh
# Build Bedrock Native.app (arm64 macOS 15+) with bundled PearRuntime + shims and licenses.
#
# Usage:
#   ./build-app.sh [--version 1.0.0] [--no-install] [--package] [--rebuild-runtime]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Bedrock Native"
BUNDLE_ID="io.github.jakezp.bedrock-native"
VERSION="1.0.0"
BUILD_NUMBER="1"
DO_INSTALL=1
DO_PACKAGE=0
REBUILD_RUNTIME=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="$2"
            shift 2
            ;;
        --build-number)
            BUILD_NUMBER="$2"
            shift 2
            ;;
        --no-install)
            DO_INSTALL=0
            shift
            ;;
        --package)
            DO_PACKAGE=1
            shift
            ;;
        --rebuild-runtime)
            REBUILD_RUNTIME=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--version X.Y.Z] [--build-number N] [--no-install] [--package] [--rebuild-runtime]" >&2
            exit 1
            ;;
    esac
done

DIST_DIR="$SCRIPT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
INSTALL_PATH="/Applications/$APP_NAME.app"
RUNTIME_CACHE="$SCRIPT_DIR/.build/pearruntime"

echo "==> Building $APP_NAME v$VERSION (release, arm64)..."
cd "$SCRIPT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/BedrockNativeLauncher"

if [[ ! -x "$EXECUTABLE" ]]; then
    echo "Error: compiled binary not found at $EXECUTABLE" >&2
    exit 1
fi

if [[ "$REBUILD_RUNTIME" -eq 1 || ! -f "$RUNTIME_CACHE/libPearRuntime.dylib" ]]; then
    echo "==> Building bundled PearRuntime + runtime shims..."
    "$SCRIPT_DIR/scripts/build-runtime.sh" "$RUNTIME_CACHE"
fi

echo "==> Generating macOS AppIcon.icns..."
ICON_WORK="$(mktemp -d)"
trap 'rm -rf "$ICON_WORK"' EXIT
ICONSET="$ICON_WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

swift - "$SCRIPT_DIR/Sources/BedrockNativeLauncher/Resources/minecraft-block.png" "$ICONSET" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
let blockPath = args[1]
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
let blockImg = NSImage(contentsOfFile: blockPath)

func renderIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.interpolationQuality = .high
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -size * 0.018), blur: size * 0.04, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48))
    cg.addPath(squircle)
    cg.setFillColor(CGColor(red: 0.05, green: 0.08, blue: 0.11, alpha: 1))
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.07, green: 0.15, blue: 0.17, alpha: 1.0),
        CGColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    let bloomColors = [
        CGColor(red: 0.16, green: 0.85, blue: 0.50, alpha: 0.34),
        CGColor(red: 0.10, green: 0.65, blue: 0.88, alpha: 0.12),
        CGColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 0.0)
    ] as CFArray
    if let rad = CGGradient(colorsSpace: cs, colors: bloomColors, locations: [0.0, 0.55, 1.0]) {
        let center = CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.04)
        cg.drawRadialGradient(rad, startCenter: center, startRadius: 0, endCenter: center, endRadius: rect.width * 0.56, options: [])
    }

    let glossRect = CGRect(x: rect.minX, y: rect.midY + rect.height * 0.1, width: rect.width, height: rect.height * 0.5)
    let glossColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.14),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let gloss = CGGradient(colorsSpace: cs, colors: glossColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(gloss, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: glossRect.minY), options: [])
    }

    if let img = blockImg {
        let blockSide = rect.width * 0.68
        let blockRect = CGRect(
            x: rect.midX - blockSide / 2,
            y: rect.midY - blockSide / 2,
            width: blockSide,
            height: blockSide
        )
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -size * 0.025), blur: size * 0.06, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
        img.draw(in: blockRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        cg.restoreGState()
    }

    cg.addPath(squircle)
    cg.setStrokeColor(CGColor(red: 0.35, green: 0.92, blue: 0.65, alpha: 0.30))
    cg.setLineWidth(max(1.0, size * 0.008))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in specs {
    if let data = renderIcon(pixelSize: px) {
        try? data.write(to: outDir.appendingPathComponent(name))
    }
}
SWIFT

iconutil -c icns "$ICONSET" -o "$ICON_WORK/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" \
         "$APP_BUNDLE/Contents/Resources/pearruntime" \
         "$APP_BUNDLE/Contents/Resources/licenses"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/BedrockNativeLauncher"
chmod 755 "$APP_BUNDLE/Contents/MacOS/BedrockNativeLauncher"
cp "$ICON_WORK/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$SCRIPT_DIR/Sources/BedrockNativeLauncher/Resources/"* "$APP_BUNDLE/Contents/Resources/"

# Bundle compiled PearRuntime + runtime shims so release users need zero runtime build steps
cp -R "$RUNTIME_CACHE/"* "$APP_BUNDLE/Contents/Resources/pearruntime/"

# Bundle licenses and third-party notices (AGPL-3.0-only & MIT compliance)
[[ -f "$SCRIPT_DIR/LICENSE" ]] && cp "$SCRIPT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/licenses/LICENSE"
[[ -f "$SCRIPT_DIR/THIRD_PARTY_NOTICES.md" ]] && cp "$SCRIPT_DIR/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/licenses/THIRD_PARTY_NOTICES.md"
[[ -f "$SCRIPT_DIR/licenses/PearRuntime-MIT.txt" ]] && cp "$SCRIPT_DIR/licenses/PearRuntime-MIT.txt" "$APP_BUNDLE/Contents/Resources/licenses/PearRuntime-MIT.txt"

if [[ -d "$BIN_DIR/BedrockNativeLauncher_BedrockNativeLauncher.bundle" ]]; then
    cp -R "$BIN_DIR/BedrockNativeLauncher_BedrockNativeLauncher.bundle" "$APP_BUNDLE/Contents/Resources/"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>BedrockNativeLauncher</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.games</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing runtime dylibs and $APP_NAME.app..."
for dylib in "$APP_BUNDLE/Contents/Resources/pearruntime/"*.dylib; do
    codesign --force --sign - --timestamp=none "$dylib"
done
codesign --force --deep --sign - --timestamp=none "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$DO_PACKAGE" -eq 1 ]]; then
    ARCHIVE_BASE="BedrockNative-v${VERSION}-macos-arm64"
    ZIP_PATH="$DIST_DIR/${ARCHIVE_BASE}.zip"
    DMG_PATH="$DIST_DIR/${ARCHIVE_BASE}.dmg"
    SHA_PATH="$DIST_DIR/SHA256SUMS.txt"

    echo "==> Packaging release ZIP ($ZIP_PATH)..."
    rm -f "$ZIP_PATH" "$DMG_PATH" "$SHA_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

    echo "==> Packaging release DMG ($DMG_PATH)..."
    DMG_STAGE="$ICON_WORK/dmg-stage"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_BUNDLE" "$DMG_STAGE/"
    ln -s /Applications "$DMG_STAGE/Applications"
    [[ -f "$SCRIPT_DIR/LICENSE" ]] && cp "$SCRIPT_DIR/LICENSE" "$DMG_STAGE/LICENSE.txt"
    [[ -f "$SCRIPT_DIR/THIRD_PARTY_NOTICES.md" ]] && cp "$SCRIPT_DIR/THIRD_PARTY_NOTICES.md" "$DMG_STAGE/THIRD_PARTY_NOTICES.md"

    hdiutil create \
        -volname "$APP_NAME $VERSION" \
        -srcfolder "$DMG_STAGE" \
        -ov -format UDZO \
        "$DMG_PATH" >/dev/null

    (
        cd "$DIST_DIR"
        shasum -a 256 "${ARCHIVE_BASE}.dmg" "${ARCHIVE_BASE}.zip" > "$SHA_PATH"
    )
    echo "==> Release artifacts ready:"
    ls -lh "$DMG_PATH" "$ZIP_PATH" "$SHA_PATH"
fi

if [[ "$DO_INSTALL" -eq 1 ]]; then
    echo "==> Installing to $INSTALL_PATH..."
    rm -rf "$INSTALL_PATH"
    cp -R "$APP_BUNDLE" "$INSTALL_PATH"
    echo "==> Installed: $INSTALL_PATH"
fi

echo "==> Done: $APP_BUNDLE"
