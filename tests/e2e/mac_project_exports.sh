#!/bin/bash
# bash tests/e2e/mac_project_exports.sh [--check-host | --bundles | new-directory-to-keep-the-dmg-and-ipa]
# Requires Xcode selected with the macOS and device iOS SDKs. No app launch.
set -euo pipefail
fail() { echo "Apple export check failed. $*" >&2; exit 1; }
[[ $# -le 1 && $(uname -s) == Darwin ]] || fail "Run on macOS with an optional new output directory."
if [[ ${1:-} == --check-host ]]; then
    # Build the archive to exercise the Examples packer as a Mac execution
    # tool. The normal PR cross-build compiles that tool for Linux.
    cd "$(dirname "$0")/../.."
    # The release builds the capture helper directly with Xcode. Exercise
    # its complete source list here, including the app's archive reader.
    (
        review="$(mktemp -d)"
        trap 'rm -f "$review/apple-review"; rmdir "$review"' EXIT
        xcrun swiftc @tools/proof/AppleReview.rsp -o "$review/apple-review"
    )
    export ISOMER_PLATFORMS=apple
    exec bazel build --config=prod --config=ci_device --compilation_mode=opt \
        --define=iso_shaker_embedded=1 //shared/app:starter_package
fi
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
output=${1:-}
bundles=0
if [[ $output == --bundles ]]; then
    bundles=1
    output=
    echo "Checking the Mac app and the iPhone IPA. DMG creation and mounting are not checked in this run."
fi
if [[ -n $output && $output != /* ]]; then output="$PWD/$output"; fi
cd "$(dirname "$0")/../.."
work=$(mktemp -d /tmp/shaker-export.XXXXXXXX)
mount="$work/volume"
mounted=0
cleanup() {
    if [[ $mounted == 1 ]]; then
        hdiutil detach -quiet "$mount" || fail "Detach $mount before removing $work."
    fi
    rm -rf "$work"
}
trap cleanup EXIT
clean() { env -i PATH="$PATH" HOME="$work" CFFIXED_USER_HOME="$work" TMPDIR="$work/" "$@"; }
for sdk in macosx iphoneos; do
    clean xcrun --sdk "$sdk" --show-sdk-path >/dev/null || fail "Missing $sdk SDK."
done

flags=(-j1 -swift-version 6 -parse-as-library -module-cache-path "$work/modules")
objects=()
for module in ShakerEditorDescription ShakerMedia ShakerWorkspace; do
    clean xcrun swiftc "${flags[@]}" -I "$work" -module-name "$module" -emit-module \
        -emit-module-path "$work/$module.swiftmodule" -whole-module-optimization \
        -emit-object Sources/"$module"/*.swift -o "$work/$module.o"
    objects+=("$work/$module.o")
done
clean xcrun swiftc "${flags[@]}" -I "$work" "${objects[@]}" \
    shared/app/ProjectExportApple.swift shared/app/ProjectExportTool.swift \
    tests/e2e/MacProjectExports.swift -o "$work/export"
check_usage() {
    local status=0
    (cd "$work" && clean "$work/export" "$@") 2>"$work/usage" || status=$?
    [[ $status == 64 ]] || fail "Expected a usage error"
    grep -q '^Usage: ' "$work/usage" || fail "Missing usage message"
}
check_usage
check_usage ""
check_usage "$work" extra
if [[ $bundles == 1 ]]; then
    clean "$work/export" --bundles "$work"
else
    clean "$work/export" "$work"
fi

check_bundle() {
    local plist="$1/Info.plist" executable="$1/$2" platform="$3" build="$4" arch="$5" minimum="$6" version="$7"
    [[ -f $plist && -x $executable && ! -L $plist && ! -L $executable ]] || fail "$platform bundle files or modes"
    if [[ $platform == MacOSX ]]; then
        clean "$work/export" --check-mac "$1"
    else
        clean "$work/export" --check-ios "$1"
    fi
    plutil -lint "$plist"
    [[ $(plutil -extract CFBundleExecutable raw -o - "$plist") == ExportedApp &&
       $(plutil -extract CFBundlePackageType raw -o - "$plist") == APPL &&
       $(plutil -extract CFBundleName raw -o - "$plist") == "Dawn Postcard" &&
       $(plutil -extract CFBundleSupportedPlatforms.0 raw -o - "$plist") == "$platform" &&
       $(plutil -extract "$minimum" raw -o - "$plist") == "$version" ]] || fail "$platform metadata"
    [[ $(xcrun lipo -archs "$executable" | xargs) == "$arch" ]] || fail "$platform CPU"
    xcrun vtool -show-build "$executable" > "$work/build"
    grep -Eiq "platform[[:space:]]+$build[[:space:]]*$" "$work/build" || fail "$platform Mach-O platform"
    grep -aFq 'A paper bird greets the sunrise' "$executable" || fail "$platform missing app"
    if grep -aFq -e 'The evening preview stays in the editor' -e "$work" "$executable"; then
        fail "$platform contains preview or staging data"
    fi
    xcrun otool -l "$executable" > "$work/commands"
    if grep -q 'cmd LC_CODE_SIGNATURE' "$work/commands"; then
        [[ $platform == MacOSX ]] || fail "Expected unsigned iOS binary"
        codesign --display --verbose=2 "$executable" 2> "$work/signature"
        grep -qx 'Signature=adhoc' "$work/signature" || fail "Unexpected signing identity"
    fi
    echo "PASS $platform $arch $version. Verified bundle, executable, private data exclusion and signing policy."
}

ipa="$work/Postcard.ipa"
unzip -tq "$ipa"
unzip -Z1 "$ipa" | sort > "$work/layout"
printf '%s\n' "Payload/Dawn Postcard.app/ExportedApp" "Payload/Dawn Postcard.app/Info.plist" | diff -u - "$work/layout"
unzip -qq "$ipa" -d "$work/ios"
check_bundle "$work/ios/Payload/Dawn Postcard.app" ExportedApp iPhoneOS IOS arm64 MinimumOSVersion 17.0

if [[ $bundles == 0 ]]; then
    hdiutil verify -quiet "$work/Postcard.dmg"
    mkdir "$mount"
    hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/Postcard.dmg"
    mounted=1
fi
app="$mount/Dawn Postcard.app"
[[ -d "$app" && ! -L "$app" ]] || fail "Mac app is missing"
# A read-only HFS volume may carry an empty filesystem event marker.
(cd "$mount" && find . -path './Dawn Postcard.app' -prune -o -print | sort) > "$work/top"
if [[ -d "$mount/.fseventsd" ]]; then
    [[ ! -L "$mount/.fseventsd" && ! -s "$mount/.fseventsd/no_log" ]] || fail "Unexpected volume metadata"
    printf '%s\n' . ./.fseventsd ./.fseventsd/no_log | diff -u - "$work/top"
else
    printf '%s\n' . | diff -u - "$work/top"
fi
(cd "$app" && find . -print | sort) > "$work/layout"
printf '%s\n' . ./Contents ./Contents/Info.plist ./Contents/MacOS ./Contents/MacOS/ExportedApp | diff -u - "$work/layout"
check_bundle "$app/Contents" MacOS/ExportedApp MacOSX MACOS "$(uname -m)" LSMinimumSystemVersion 14.0
if [[ $mounted == 1 ]]; then
    hdiutil detach -quiet "$mount"
    mounted=0
fi

if [[ -n $output ]]; then
    mkdir -m 700 "$output"
    cp "$work/Postcard.dmg" "$ipa" "$output/"
fi
