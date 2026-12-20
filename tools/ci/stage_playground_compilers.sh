#!/bin/bash
# The Playground's compilers that Bazel doesn't make, staged by SHA-256
# from the assets of this repository's `compilers` release on GitHub (each
# archive an asset named by its SHA-256: a new one is uploaded there by a
# maintainer, then its SHA-256 changed here) into the checkout's gitignored
# folders, where the apps' BUILD files find them
# (AGENTS.md, "The staged compilers"):
#
#   ios-simulator  apple/playground_ios_application/embedded_toolchain/
#                  {iphonesimulator,data}: the compiler linked into the
#                  simulator's app (--define iso_playground_embedded=1)
#   ios-device     apple/playground_ios_application/embedded_toolchain/
#                  {iphoneos,data}: the same for the iPhone and iPad (the
#                  device build); data is the same as the simulator's, so
#                  either may be staged after the other
#   macos          apple/playground_macos_application/staged_toolchain/:
#                  the Mac's compiler (a playground_toolchain/ tree a Mac's
#                  Bazel assembled, arm64), which its Resources take instead
#                  of the building machine's (shared/compiler/toolchain.bzl),
#                  as a Mac app built on Linux must
#   android        android/playground_android_application/toolchain/: the
#                  compiler the APK carries (arm64's)
#   android-x86_64 android/playground_android_application/toolchain/native-x86_64/:
#                  the same compiler built for x86_64, for emulators on
#                  x86_64 machines (GitHub's Ubuntu runners); after android,
#                  whose folder it goes in
#   web            web/playground_web_application/staged_toolchain/: the
#                  browser's compiler, as stage_bundle.sh writes it
#                  (manifest.json, bundle.bin.gz, the gzipped binaries), which
#                  package_site.sh --toolchain-from takes; its compiler,
#                  linker and macro plugins are reused, the rest staged fresh
#
#   tools/ci/stage_playground_compilers.sh <name>…
#
# The proof stages the simulator's, Android's (x86_64's too) and the
# browser's (tools/ci/proof.sh); the publishing jobs the device's, Android's
# and the browser's. The Mac's is for a Mac app built on Linux: CI builds it
# on a Mac, whose own compiler Bazel assembles. A folder already staged from
# the same archive is kept; one staged by hand (a checkout of an agent's: no
# .sha256 in it, nor, for the iPhone's, in either platform's folder) is kept
# as it is. With curl, from GitHub's public download URL (no token), each
# archive checked against its SHA-256 before it is unpacked.
#
#   PLAYGROUND_COMPILERS  where the archives are, each named by its SHA-256:
#                    a URL (default: this repository's `compilers` release,
#                    https://github.com/AttilaTheFun/playground/releases/download/compilers)
#                    or a folder
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IOS_SIMULATOR_TOOLCHAIN=1eb52eb470019b2ac3066a93955e562afe19d295e4b30585c73cd5892c048c4d
IOS_DEVICE_TOOLCHAIN=d864eaa5b9f259305bf19adc6a3584093c847df896624bb09bb7a9a1d84c1157
MACOS_TOOLCHAIN=f505d6f9b0ae4f715eae88bdf3ca335e5586ba0ab46c72eab0dbdbce00ad2efa
ANDROID_TOOLCHAIN=c8feabf8c6f379f4da714b9d1ed7915bfdc2cf9d02c90465bafb05278581f8b4
# tools/playground_toolchain/build_android_in_container.sh x86_64's
# native-x86_64.tar.zst (2026-11-10, a Shireworks container).
ANDROID_X86_64_TOOLCHAIN=8cd6f615a39c99f8baa9a5d12048f5efc9c1e4421937fe942eedba1f98c4b35d
WEB_TOOLCHAIN=70d0bc49c7cb2cbb9b8aa93370a6154b0343ab84d02bdfbc38e8e2292c3e8b38
playground="$ROOT"

[ $# -gt 0 ] || { echo "usage: tools/ci/stage_playground_compilers.sh ios-simulator|ios-device|macos|android|android-x86_64|web…" >&2; exit 2; }
work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/playground-compilers.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# An archive, by its SHA-256, from PLAYGROUND_COMPILERS (a URL or a folder).
compilers="${PLAYGROUND_COMPILERS:-https://github.com/AttilaTheFun/playground/releases/download/compilers}"
fetch() {
    case "$compilers" in
        http://* | https://*) curl -fsSL --retry 5 --retry-all-errors -o "$2" "${compilers%/}/$1" ||
            { echo "::error::no compiler archive $1 at $compilers"; exit 1; } ;;
        *) cp "$compilers/$1" "$2" || { echo "::error::no compiler archive $1 in $compilers"; exit 1; } ;;
    esac
}
sha256() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# An archive, unpacked into <into>, which it makes
# <folder>. <hand> (default <folder>) with no .sha256 in it or its folders
# was staged by hand, and is kept.
stage() {
    local sha="$1" folder="$2" into="$3" hand="${4:-$2}"
    if [ "$(cat "$folder/.sha256" 2> /dev/null)" = "$sha" ]; then return 0; fi
    if [ -d "$hand" ] && [ -z "$(find "$hand" -maxdepth 2 -name .sha256 -print -quit)" ]; then return 0; fi
    # A toolchain archive can unpack read-only folders (mode 0555).
    [ -e "$folder" ] && chmod -R u+w "$folder"
    rm -rf "$folder"
    fetch "$sha" "$work/$sha.tar"
    [ "$(sha256 "$work/$sha.tar")" = "$sha" ] || { echo "::error::$sha's bytes don't match it"; exit 1; }
    mkdir -p "$into"
    # gzip, or zstd (the Android compilers built in a container).
    if [ "$(head -c 4 "$work/$sha.tar" | od -An -tx1 | tr -d ' ')" = 28b52ffd ]; then
        command -v zstd > /dev/null || { echo "::error::zstd, for $sha's archive, isn't installed"; exit 1; }
        zstd -dc "$work/$sha.tar" | tar -xf - -C "$into"
    else
        tar -xzf "$work/$sha.tar" -C "$into"
    fi
    rm "$work/$sha.tar"
    chmod u+w "$folder"
    echo "$sha" > "$folder/.sha256"
}

ios="$playground/apple/playground_ios_application"
for name in "$@"; do
    case "$name" in
        # One embedded_toolchain/, a folder a platform: each platform's
        # archive replaces its own folder (and writes data, the same in both).
        ios-simulator)
            stage "$IOS_SIMULATOR_TOOLCHAIN" "$ios/embedded_toolchain/iphonesimulator" "$ios" "$ios/embedded_toolchain" ;;
        ios-device)
            stage "$IOS_DEVICE_TOOLCHAIN" "$ios/embedded_toolchain/iphoneos" "$ios" "$ios/embedded_toolchain" ;;
        macos)
            stage "$MACOS_TOOLCHAIN" "$playground/apple/playground_macos_application/staged_toolchain" \
                "$playground/apple/playground_macos_application" ;;
        android)
            stage "$ANDROID_TOOLCHAIN" "$playground/android/playground_android_application/toolchain" \
                "$playground/android/playground_android_application" ;;
        android-x86_64)
            stage "$ANDROID_X86_64_TOOLCHAIN" "$playground/android/playground_android_application/toolchain/native-x86_64" \
                "$playground/android/playground_android_application/toolchain" ;;
        web)
            stage "$WEB_TOOLCHAIN" "$playground/web/playground_web_application/staged_toolchain" \
                "$playground/web/playground_web_application" ;;
        *) echo "stage_playground_compilers: no compiler named $name (ios-simulator, ios-device, macos, android, android-x86_64, web)" >&2; exit 2 ;;
    esac
    echo "stage_playground_compilers: $name staged"
done
