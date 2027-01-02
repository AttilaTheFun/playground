#!/bin/bash
# Run against an already booted iPhone simulator in the Apple CI container.
# The temporary app uses SwiftUI and the same audio drivers as Shaker.
set -euo pipefail
device=${1:?Usage: bash tests/ios_ui_probe/audio-session.sh SIMULATOR_UDID [--session-only]}
shift
if [[ $# -gt 0 && ( $# != 1 || "$1" != --session-only ) ]]; then
    echo "Expected only an optional --session-only after the simulator ID." >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
work="$(mktemp -d "${TMPDIR:-/tmp}/shaker-audio.XXXXXXXX")"
app="$work/AudioSessionProbe.app"
identifier="com.LoganShire.Shaker.AudioProbe-$(uuidgen)"
installed=no
cleanup() {
    if [[ "$installed" == yes ]]; then
        xcrun simctl uninstall "$device" "$identifier" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$app"

args=(-swift-version 6 -parse-as-library -target "$(uname -m)-apple-ios18.0-simulator"
      -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -j 2)
xcrun --sdk iphonesimulator swiftc "${args[@]}" -module-name ShakerMedia \
    -emit-library -static -emit-module -emit-module-path "$work/ShakerMedia.swiftmodule" \
    Sources/ShakerMedia/{MediaBytes,MediaBuffers,SampleInstrument,SustainLoop,InstrumentPerformance,InstrumentMixer,SpectralTransform}.swift \
    -o "$work/libShakerMedia.a"
xcrun --sdk iphonesimulator swiftc "${args[@]}" -I "$work" -L "$work" -lShakerMedia \
    shared/app/Audition{Engine,EngineApple,Lifecycle,PianoDevice,PianoNative,Stream,ViewLevels}.swift \
    tests/ios_ui_probe/AudioSessionProbe.swift -o "$app/AudioSessionProbe"
cat >"$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>$identifier</string>
    <key>CFBundleExecutable</key><string>AudioSessionProbe</string>
    <key>CFBundleName</key><string>AudioSessionProbe</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>MinimumOSVersion</key><string>18.0</string>
    <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
    <key>UILaunchScreen</key><dict/>
    <key>UIApplicationSceneManifest</key><dict>
        <key>UIApplicationSupportsMultipleScenes</key><false/>
    </dict>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$app"
xcrun simctl install "$device" "$app"
installed=yes
report="$(xcrun simctl get_app_container "$device" "$identifier" data)/Documents/report.txt"
xcrun simctl launch "$device" "$identifier" "$@"
for _ in {1..150}; do
    if [[ -f "$report" ]] && grep -qE '^(PASS|FAIL)' "$report"; then
        cat "$report"
        grep -qx PASS "$report"
        exit 0
    fi
    sleep 1
done
if [[ -f "$report" ]]; then cat "$report"; fi
echo "The simulator did not complete the audio session check." >&2
exit 1
