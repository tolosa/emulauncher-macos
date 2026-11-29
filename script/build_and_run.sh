#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in
    run|--build|--verify|--logs|--telemetry|--debug) ;;
    *) echo "Usage: $0 [run|--build|--verify|--logs|--telemetry|--debug]" >&2; exit 2 ;;
esac
case "${CONFIGURATION:-Release}" in
    debug|Debug) configuration=Debug ;;
    release|Release) configuration=Release ;;
    *) echo "CONFIGURATION must be Debug or Release." >&2; exit 2 ;;
esac

derived_data="$PWD/DerivedData"
xcodebuild -project EmuLauncher.xcodeproj -scheme EmuLauncher \
    -configuration "$configuration" -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$derived_data" EMULAUNCHER_INSTALL_IN_APPLICATIONS=NO build

if [[ "$mode" != --build ]] && pgrep -x EmuLauncher >/dev/null 2>&1; then
    osascript -e 'tell application id "dev.emulauncher.mac" to quit'
    for ((i=0; i<40; i++)); do pgrep -x EmuLauncher >/dev/null || break; sleep .1; done
    if pgrep -x EmuLauncher >/dev/null; then echo "EmuLauncher is still running." >&2; exit 1; fi
fi

dist="$PWD/dist"
app="$dist/EmuLauncher.app"
mkdir -p "$dist"
staging="$(mktemp -d "$dist/.EmuLauncher.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$derived_data/Build/Products/$configuration/EmuLauncher.app" "$staging/EmuLauncher.app"
rm -rf "$app"
mv "$staging/EmuLauncher.app" "$app"
rmdir "$staging"
trap - EXIT

case "$mode" in
    --build) exit 0 ;;
    --debug) exec lldb -- "$app/Contents/MacOS/EmuLauncher" ;;
esac
open -n "$app"
case "$mode" in
    --verify) sleep 1; pgrep -x EmuLauncher ;;
    --logs|--telemetry) /usr/bin/log stream --info --predicate 'process == "EmuLauncher"' ;;
esac
