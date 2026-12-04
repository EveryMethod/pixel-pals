#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

config="debug"
should_open=1
for arg in "$@"; do
    case "$arg" in
        --release) config="release" ;;
        --no-open) should_open=0 ;;
    esac
done

swift build -c "$config" --product PixelPals
bin_dir=$(swift build -c "$config" --show-bin-path)
binary="$bin_dir/PixelPals"

if [[ ! -x "$binary" ]]; then
    echo "Built executable not found at $binary" >&2
    exit 1
fi

app=".build/PixelPals.app"
resources_dir="$app/Contents/Resources"
frameworks_dir="$app/Contents/Frameworks"
mkdir -p "$app/Contents/MacOS" "$resources_dir" "$frameworks_dir"

cp "$binary" "$app/Contents/MacOS/PixelPals"
cp Info.plist "$app/Contents/Info.plist"

# Embed RiveRuntime.framework so the standalone .app resolves @rpath/RiveRuntime.framework cleanly.
rive_fw=""
for candidate in \
    "$bin_dir/RiveRuntime.framework" \
    ".build/artifacts/rive-ios/RiveRuntime/RiveRuntime.xcframework/macos-arm64_x86_64/RiveRuntime.framework"
do
    if [[ -d "$candidate" ]]; then
        rive_fw="$candidate"
        break
    fi
done
if [[ -n "$rive_fw" ]]; then
    rm -rf "$frameworks_dir/RiveRuntime.framework"
    cp -R "$rive_fw" "$frameworks_dir/RiveRuntime.framework"
    if ! otool -l "$app/Contents/MacOS/PixelPals" | grep -q "@executable_path/../Frameworks"; then
        install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/PixelPals"
    fi
fi

# Sync declarative manifest, Rive vector assets, and legacy sprite-sheet images automatically.
rm -f "$resources_dir"/*.png(N) "$resources_dir"/*.riv(N) "$resources_dir"/sequences.json
if [[ -f assets/sequences.json ]]; then
    cp assets/sequences.json "$resources_dir/sequences.json"
fi
for asset in assets/*.png(N); do
    cp "$asset" "$resources_dir/$(basename "$asset")"
done
for riv in assets/*.riv(N); do
    cp "$riv" "$resources_dir/$(basename "$riv")"
done

# Ad-hoc sign embedded framework first, then the app bundle (required on Apple Silicon after install_name_tool).
if [[ -d "$frameworks_dir/RiveRuntime.framework" ]]; then
    codesign --force --sign - "$frameworks_dir/RiveRuntime.framework"
fi
codesign --force --sign - "$app"

if (( should_open )); then
    open "$app"
fi
