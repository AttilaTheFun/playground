#!/bin/bash
# Packages Shaker's web site as shaker-site.tar.gz, the asset a
# GitHub release carries and the Build workflow's release job deploys to
# https://attilathefun.github.io/shaker/. NOT run by any build or test:
# publishing is deliberate (docs/shaker_web.md, "Publishing"); the Build
# workflow's alpha job runs it for a draft release, and the proof for its
# web pictures.
#
#   tools/shaker/package_site.sh --toolchain-from <dir> [--out <file>] [--slice <dir>]
#
#   --toolchain-from  a staged in-browser toolchain: an earlier site's
#                     app/toolchain (manifest.json, bundle.bin.gz,
#                     swift-frontend.wasm*.gz, wasm-ld.wasm*.gz), or what
#                     tools/browser_toolchain/stage_bundle.sh writes from a
#                     fresh compiler build. Its compiler, linker and macro
#                     plugins don't depend on Isomer and are reused as they
#                     are; everything that does is staged fresh from this tree.
#   --out             the archive (default: shaker-site.tar.gz in the
#                     current directory)
#   --slice           the Swift SDK's wasm32-unknown-wasip1 slice (default:
#                     the one in this module's Bazel output base)
#
# What it does, from this repository's root (wherever it is run from):
#   1. `bazel build -c opt` the whole site (//web/splash_web_application:site:
#      the front page at the root, Shaker under app/; -c opt
#      because iOS Safari overflows its stack on an -Onone page) and the SDK
#      Shaker's projects compile against
#      (//apple/shaker_ios_application:shaker_sdk).
#   2. Unpacks the compiler and the linker from the given toolchain (gunzips
#      them, joining their parts in the manifest's order) and its macro
#      plugins (out of bundle.bin.gz, at the manifest's offsets).
#   3. Stages the toolchain with tools/browser_toolchain/stage_bundle.sh
#      against this tree's SDK and the Swift SDK's wasip1 slice, and puts
#      what the page loads (manifest.json, bundle.bin.gz and the gzipped
#      binaries) in app/toolchain/.
#   4. Builds each template ahead with that toolchain and the page's own
#      driver, under Node (web/shaker_web_application/prebuild_templates.mjs),
#      into app/prebuilt/<toolchain version>/: opening an unedited
#      template then builds nothing in the browser (shaker#117).
#   5. Writes the archive: the site at its root, with a .nojekyll, every file
#      under 95 MB (stage_bundle.sh splits a binary that would not be).
#   6. Checks that exact archive and writes the Orbit and site inventories
#      and the changes since the published release beside it.
#
# Then, by hand: `gh release upload <tag> shaker-site.tar.gz` (before
# the release is published, or `gh workflow run build.yml -f run=pages -f tag=<tag>` after). Run in
# CI's Linux container.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"   # the shaker module
FROM=""; OUT="$PWD/shaker-site.tar.gz"; SLICE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --toolchain-from) FROM="$2"; shift 2;;
        --out) OUT="$2"; shift 2;;
        --slice) SLICE="$2"; shift 2;;
        *) echo "unknown argument $1" >&2; exit 2;;
    esac
done
[ -f "$FROM/manifest.json" ] && [ -f "$FROM/bundle.bin.gz" ] || {
    echo "usage: package_site.sh --toolchain-from <staged toolchain dir> [--out <file>] [--slice <dir>]" >&2
    echo "  (a staged toolchain has manifest.json and bundle.bin.gz)" >&2; exit 2; }
FROM="$(cd "$FROM" && pwd)"
[ -z "$SLICE" ] || SLICE="$(cd "$SLICE" && pwd)"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT";; esac
WORK="$(mktemp -d)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

# 1. The site and the SDK.
cd "$ROOT"
SITE_TARGET=//web/splash_web_application:site
SDK_TARGET=//apple/shaker_ios_application:shaker_sdk
bazel build -c opt "$SITE_TARGET" "$SDK_TARGET" //tools/shaker_game:release_inventory
INVENTORY="$(bazel info -c opt bazel-bin)/tools/shaker_game/release_inventory"
EXEC_ROOT="$(bazel info -c opt execution_root)"
# A target's output holding `$2`. cquery can name a target's output in more
# than one configuration (the SDK under the build's and under a transition's),
# only one of which was built: take the one that has the file.
output_of() {
    bazel cquery -c opt --output=files "$1" 2>/dev/null | while read -r file; do
        [ -e "$EXEC_ROOT/$file/$2" ] && { echo "$EXEC_ROOT/$file"; break; }
    done
    return 0  # none: the checks below say which is missing
}
SITE="$(output_of "$SITE_TARGET" index.html)"; SDK_OUT="$(output_of "$SDK_TARGET" manifest.json)"
[ -f "$SITE/index.html" ] && [ -f "$SITE/app/index.html" ] || { echo "no site at $SITE" >&2; exit 1; }
[ -f "$SITE/play/index.html" ] && [ -d "$SITE/runtime/ftls" ] || {
    echo "Missing the Swift player. Package the release site on Linux." >&2; exit 1; }
[ -f "$SDK_OUT/manifest.json" ] || { echo "no Shaker SDK at $SDK_OUT" >&2; exit 1; }
if [ -z "$SLICE" ]; then
    # rules_swift's wasm SDK repository (named for the host: _xcode on a Mac).
    SLICE="$(ls -d "$(bazel info output_base)"/external/rules_swift++swift+swift_toolchain_wasm_sdk*/*.artifactbundle/*/wasm32-unknown-wasip1 2>/dev/null | head -1)"
    [ -n "$SLICE" ] || { echo "no wasm32-unknown-wasip1 slice in the output base; pass --slice" >&2; exit 1; }
fi
mkdir -p "$WORK/sdk"
cp -RL "$SDK_OUT"/. "$WORK/sdk"/   # dereference: bazel outputs can be symlink trees
chmod -R u+w "$WORK/sdk"

# 2. The compiler, the linker and the macro plugins of the given toolchain.
mkdir -p "$WORK/bin"
python3 -I - "$FROM" "$WORK/bin" > "$WORK/plugins.txt" <<'PY'
import gzip, json, os, shutil, sys
src, out = sys.argv[1], sys.argv[2]
manifest = json.load(open(os.path.join(src, "manifest.json")))

def unpack(entry, name):
    # An entry is a file name or a list of parts, each served gzipped as
    # <name>.gz (or raw), joined in order (compiler_worker.js's partStream).
    target = os.path.join(out, name)
    with open(target, "wb") as dest:
        for part in entry if isinstance(entry, list) else [entry]:
            path = os.path.join(src, part)
            if os.path.exists(path + ".gz"):
                with gzip.open(path + ".gz", "rb") as data: shutil.copyfileobj(data, dest, 1 << 20)
            else:
                with open(path, "rb") as data: shutil.copyfileobj(data, dest, 1 << 20)
    with open(target, "rb") as check:
        if check.read(4) != b"\0asm": sys.exit(f"{name} from {src} is not WebAssembly")

unpack(manifest["frontend"], "swift-frontend.wasm")
unpack(manifest["linker"], "wasm-ld.wasm")
# Plugins live inside the bundle: its files are concatenated in the
# manifest's order, each at its offset.
files = {f["path"]: f for f in manifest["files"]}
with gzip.open(os.path.join(src, manifest["bundle"] + ".gz"), "rb") as bundle:
    for plugin in manifest.get("plugins", []):
        entry = files[plugin["path"]]
        bundle.seek(entry["offset"])
        data = bundle.read(entry["size"])
        if len(data) != entry["size"] or data[:4] != b"\0asm": sys.exit(f"{plugin['path']} is not in the bundle")
        path = os.path.join(out, os.path.basename(plugin["path"]))
        open(path, "wb").write(data)
        # stage_bundle.sh's --plugin spec: <file>#<module>,<module>…
        print(path + "#" + ",".join(plugin["modules"]))
PY
PLUGIN_ARGS=()
while read -r spec; do PLUGIN_ARGS+=(--plugin "$spec"); done < "$WORK/plugins.txt"
[ ${#PLUGIN_ARGS[@]} -gt 0 ] || echo "warning: $FROM has no macro plugins; @Observable will not compile" >&2

# 3. The toolchain against this tree's SDK.
"$ROOT/tools/browser_toolchain/stage_bundle.sh" \
    --frontend "$WORK/bin/swift-frontend.wasm" --linker "$WORK/bin/wasm-ld.wasm" \
    ${PLUGIN_ARGS[@]+"${PLUGIN_ARGS[@]}"} \
    --slice "$SLICE" --sdk "$WORK/sdk" --out "$WORK/toolchain"

# 4. The site: the Bazel tree dereferenced (bazel-bin sites are symlink
# trees; the first publish once pushed dangling symlinks) and the toolchain
# files the page fetches (the stage's loose files are for debugging only).
mkdir -p "$WORK/site"
cp -RL "$SITE"/. "$WORK/site"/
chmod -R u+w "$WORK/site"
mkdir -p "$WORK/site/app/toolchain"
cp "$WORK/toolchain/manifest.json" "$WORK/toolchain/bundle.bin.gz" \
    "$WORK/toolchain"/swift-frontend.wasm*.gz "$WORK/toolchain"/wasm-ld.wasm*.gz \
    "$WORK/site/app/toolchain/"
# 4b. The templates built ahead with that toolchain and the page's driver
# (web/shaker_web_application/prebuild_templates.mjs, under Node), so
# opening an unedited template builds nothing in the browser
# (shaker#117).
node "$ROOT/web/shaker_web_application/prebuild_templates.mjs" \
    --toolchain "$WORK/site/app/toolchain" --driver "$WORK/site/app/toolchain_driver.js" \
    --assets "$WORK/site/app/assets" --out "$WORK/site/app/prebuilt"
touch "$WORK/site/.nojekyll"
if find "$WORK/site" -type f -size +95M | grep -q .; then
    find "$WORK/site" -type f -size +95M -print | sed 's/^/over 95 MB: /' >&2; exit 1
fi
# No owner names and no macOS metadata (._ files, xattrs) in the archive.
rm -f "$OUT"
# A Mac's bsdtar or Linux's GNU tar (the proof packages it in a container).
if tar --version | grep -q GNU; then
  tar --no-xattrs --numeric-owner --owner=0 --group=0 -czf "$OUT" -C "$WORK/site" .
else
  tar --no-mac-metadata --no-xattrs --numeric-owner --uid 0 --gid 0 -czf "$OUT" -C "$WORK/site" .
fi
# Inspect the bytes the release will attach, including the original player
# and its compilers. Keep the review inventory outside the public site.
# Keep /shaker/orbit/ stable. Orbit keys Continue and discoveries by folder.
BASELINE=0.74.1
SUMMARY="$("$INVENTORY" --archive "$OUT" --manifest "$ROOT/tools/shaker_game/pages.sha256" \
    --output "$OUT.orbit.tsv" --baseline "$ROOT/tools/shaker_game/site-$BASELINE.tsv" --report-prefix "$OUT")"
echo "$SUMMARY"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "### Public site changes since $BASELINE"
        echo "$SUMMARY"
        echo
        echo '```'
        cat "$OUT.changes.tsv"
        echo '```'
        echo
        echo '### Orbit game and guide'
        echo 'The 16 player and runtime files match pages.sha256.'
        echo
        echo '```'
        sha256sum "$OUT" | cut -d' ' -f1 | sed 's/^/shaker-site.tar.gz SHA-256  /'
        printf 'Path\tBytes\tSHA-256\n'
        cat "$OUT.orbit.tsv"
        echo '```'
    } >> "$GITHUB_STEP_SUMMARY"
fi
largest="$(find "$WORK/site" -type f -exec wc -c {} + | grep -v ' total$' | sort -n | tail -1 | sed 's/^ *//')"
echo "wrote $OUT: $(wc -c < "$OUT" | tr -d ' ') bytes, $(find "$WORK/site" -type f | wc -l | tr -d ' ') files"
echo "largest file: ${largest#* "$WORK/site/"} (${largest%% *} bytes)"
echo "next: gh release upload <tag> $OUT"
