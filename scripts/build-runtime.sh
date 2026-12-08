#!/bin/zsh
# Build libPearRuntime.dylib + libcxxcompat.dylib for Mac Catalyst (arm64-apple-ios15.0-macabi).
# Pure shell + Apple clang++ (no Python required).
#
# Combines pinned PearRuntime (MIT, https://github.com/denizomer10/PearRuntime) with the
# Objective-C++ runtime shims in ./runtime-shims (AGPL-3.0-only, derived from Blockintosh).
#
# Usage:
#   ./scripts/build-runtime.sh [output_dir]
#   Default output_dir: ~/Library/Application Support/BedrockOnMacOS/ios/runtime/f25e65e12f83
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SHIMS_DIR="$REPO_ROOT/runtime-shims"

RUNTIME_REPO="https://github.com/denizomer10/PearRuntime.git"
RUNTIME_COMMIT="f25e65e12f839556b0df04884e398695846a276a"
RUNTIME_COMMIT_SHORT="${RUNTIME_COMMIT:0:12}"
RUNTIME_MODULES=(core input graphics graphics-metal device storage services performance)
CATALYST_TARGET="arm64-apple-ios15.0-macabi"
IOS_SUPPORT="/System/iOSSupport"
LINK_FRAMEWORKS=(Foundation UIKit GameController QuartzCore Metal CoreGraphics Security AppKit AudioToolbox)

DEFAULT_DEST="$HOME/Library/Application Support/BedrockOnMacOS/ios/runtime/$RUNTIME_COMMIT_SHORT"
DEST="${1:-$DEFAULT_DEST}"

if [[ ! -d "$SHIMS_DIR" ]]; then
    echo "Error: runtime-shims directory not found at $SHIMS_DIR" >&2
    exit 1
fi

if [[ -n "${BOM_XCODE:-}" && -d "$BOM_XCODE" ]]; then
    export DEVELOPER_DIR="$BOM_XCODE"
fi

SDK="$(xcrun --sdk macosx --show-sdk-path)"
FRAMEWORKS="$SDK$IOS_SUPPORT/System/Library/Frameworks"
COMPILER="$(xcrun --find clang++)"

if [[ ! -d "$FRAMEWORKS" ]]; then
    echo "Error: Mac Catalyst SDK frameworks not found at $FRAMEWORKS" >&2
    echo "Install Xcode Command Line Tools (xcode-select --install) or Xcode." >&2
    exit 1
fi

WORK="$(mktemp -d -t pearruntime-build.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

SOURCE="$WORK/source"
OBJECTS="$WORK/objects"
OUTPUT="$WORK/out"
mkdir -p "$SOURCE" "$OBJECTS" "$OUTPUT"

echo "==> Fetching PearRuntime ($RUNTIME_COMMIT_SHORT)..."
git init -q "$SOURCE"
git -C "$SOURCE" fetch -q --depth 1 "$RUNTIME_REPO" "$RUNTIME_COMMIT"
git -C "$SOURCE" checkout -q FETCH_HEAD

HEAD_SHA="$(git -C "$SOURCE" rev-parse HEAD)"
if [[ "$HEAD_SHA" != "$RUNTIME_COMMIT" ]]; then
    echo "Error: PearRuntime checkout is $HEAD_SHA, expected $RUNTIME_COMMIT" >&2
    exit 1
fi

BASE_VERSION="$(tr -d '[:space:]' < "$SOURCE/VERSION")"
FULL_VERSION="${BASE_VERSION}+bedrock-native"

COMMON_FLAGS=(
    -target "$CATALYST_TARGET"
    -isysroot "$SDK"
    -iframework "$FRAMEWORKS"
    -I "$SOURCE/include"
    -std=c++17
    -fobjc-arc
    -O2
    -mcpu=apple-m1
    -fno-omit-frame-pointer
    "-DPEAR_RUNTIME_VERSION=\"$FULL_VERSION\""
)

echo "==> Compiling PearRuntime ($FULL_VERSION) + runtime shims..."

# DeviceProfile.mm compiles as plain C++
"$COMPILER" -x c++ -target "$CATALYST_TARGET" -isysroot "$SDK" -O2 \
    -I "$SOURCE/include" -std=c++17 \
    -c "$SOURCE/modules/device/DeviceProfile.mm" \
    -o "$OBJECTS/DeviceProfile.o"

MAX_JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
PIDS=()

compile_unit() {
    local module="$1"
    local src="$2"
    local stem="${src:t:r}"
    "$COMPILER" "${COMMON_FLAGS[@]}" \
        "-DPEAR_RUNTIME_MODULE=\"$module\"" \
        -include PearRuntime.h \
        -c "$src" \
        -o "$OBJECTS/${module}-${stem}.o"
}

wait_one() {
    local pid="${PIDS[1]}"
    PIDS=("${PIDS[@]:1}")
    wait "$pid"
}

for module in "${RUNTIME_MODULES[@]}"; do
    for src in "$SOURCE/modules/$module"/*.mm(N); do
        [[ "${src:t}" == "DeviceProfile.mm" ]] && continue
        compile_unit "$module" "$src" &
        PIDS+=($!)
        if (( ${#PIDS[@]} >= MAX_JOBS )); then
            wait_one
        fi
    done
done

for src in "$SHIMS_DIR"/*.mm(N); do
    compile_unit "bedrock-native" "$src" &
    PIDS+=($!)
    if (( ${#PIDS[@]} >= MAX_JOBS )); then
        wait_one
    fi
done

for pid in "${PIDS[@]}"; do
    wait "$pid"
done

echo "==> Linking libPearRuntime.dylib and libcxxcompat.dylib..."
LINK_ARGS=()
for fw in "${LINK_FRAMEWORKS[@]}"; do
    LINK_ARGS+=(-framework "$fw")
done

"$COMPILER" \
    -target "$CATALYST_TARGET" \
    -isysroot "$SDK" \
    -iframework "$FRAMEWORKS" \
    -dynamiclib \
    -Wl,-undefined,dynamic_lookup \
    -Wl,-dead_strip \
    -fobjc-arc \
    "${LINK_ARGS[@]}" \
    -install_name "@rpath/libPearRuntime.dylib" \
    -o "$OUTPUT/libPearRuntime.dylib" \
    "$OBJECTS"/*.o

"$COMPILER" \
    -target "$CATALYST_TARGET" \
    -isysroot "$SDK" \
    -dynamiclib \
    "-Wl,-reexport_library,$SDK/usr/lib/libc++.1.tbd" \
    -install_name "@rpath/libcxxcompat.dylib" \
    -o "$OUTPUT/libcxxcompat.dylib" \
    "$SOURCE/compat/cxxcompat.cpp"

MISSING_PEAR="$(nm -u "$OUTPUT/libPearRuntime.dylib" | grep -E 'Pear' || true)"
if [[ -n "$MISSING_PEAR" ]]; then
    echo "Error: unresolved PearRuntime symbols:" >&2
    echo "$MISSING_PEAR" >&2
    exit 1
fi

echo "==> Ad-hoc signing runtime libraries..."
for dylib in "$OUTPUT"/*.dylib; do
    codesign --force --sign - --timestamp=none "$dylib"
done

cp "$SOURCE/LICENSE" "$OUTPUT/LICENSE.PearRuntime"

MODULES_JSON=""
for module in "${RUNTIME_MODULES[@]}"; do
    [[ -n "$MODULES_JSON" ]] && MODULES_JSON+=", "
    MODULES_JSON+="\"$module\""
done

cat > "$OUTPUT/build.json" <<EOF
{
  "repository": "$RUNTIME_REPO",
  "commit": "$RUNTIME_COMMIT",
  "modules": [$MODULES_JSON],
  "version": "$FULL_VERSION",
  "sdk": "${SDK:t}",
  "target": "$CATALYST_TARGET"
}
EOF

mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"
mv "$OUTPUT" "$DEST"

echo "==> Built runtime at: $DEST"
ls -lh "$DEST/libPearRuntime.dylib" "$DEST/libcxxcompat.dylib"
