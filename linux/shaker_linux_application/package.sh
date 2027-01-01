#!/usr/bin/env bash
# Packages Shaker for Linux as one directory a Linux desktop runs (its
# Swift runtime included): run in a Linux container after building, from
# this repository's root (tools/ci/proof.sh's, when the proof names Linux).
# It lands in the container's home, and the caller brings it out.
#
#   <out>/shaker              the app
#   <out>/shaker_wasm_loader  a build's window
#   <out>/shaker_toolchain/   the compiler (swift-frontend, wasm-ld, the wasm SDK)
#   <out>/shaker_sdk/         what a project compiles against
#   <out>/Examples.zip        the editable starter package, installed once
#   <out>/lib/                    the Swift runtime (LD_LIBRARY_PATH; the compiler's too)
#   <out>/run.sh                  runs the app
#
#   package.sh [<out> [<the build's bazel flags…>]]   e.g. package.sh /root/shaker-linux -c opt
set -euo pipefail
out="${1:-/root/shaker-linux}"
[ $# -gt 0 ] && shift
rm -rf "$out" && mkdir -p "$out/lib"
# The outputs of the build that ran: the same flags name its configuration.
# cquery names them under the execution root (the workspace's bazel-out
# link isn't there in a checkout mounted into the container).
execution_root="$(bazel info execution_root 2>/dev/null)"
files() { bazel cquery "$@" --output=files 2>/dev/null | sed "s|^|$execution_root/|"; }
output_base="$(bazel info output_base 2>/dev/null)"
flags=("$@")
cp -L "$(files "${flags[@]}" //linux/shaker_linux_application:shaker_linux_application_bin)" "$out/shaker"
cp -L "$(files "${flags[@]}" //linux/shaker_linux_application:shaker_wasm_loader)" "$out/shaker_wasm_loader"
cp -RL "$(files "${flags[@]}" //shared/compiler:toolchain)/shaker_toolchain" "$out/shaker_toolchain"
cp -RL "$(files "${flags[@]}" //apple/shaker_ios_application:shaker_sdk)" "$out/shaker_sdk"
cp -L "$(files "${flags[@]}" //shared/app:starter_package)" "$out/Examples.zip"
# Bazel's outputs are read-only; the copies are the package's own.
chmod -R u+w "$out/shaker_toolchain" "$out/shaker_sdk"
# The swift.org toolchain is Ubuntu 24.04's: its lld loads libxml2.so.2 (and
# ICU 74 under it), which newer releases have under other names. They go in
# lib/ with the Swift runtime (run.sh puts it on LD_LIBRARY_PATH, which the
# compiler's processes inherit).
for tool in wasm-ld swift-frontend; do
  ldd "$out/shaker_toolchain/usr/bin/$tool" | awk '/libxml2|libicu/ {print $3}' | while read -r library; do
    cp -L "$library" "$out/lib/"
  done
done
# The repository itself may be a symlink into Bazel's shared cache.
for runtime in "$output_base"/external/rules_swift++swift+swift_toolchain_ubuntu*/usr/lib/swift/linux; do
  if [[ -f "$runtime/libswiftCore.so" ]]; then
    cp -L "$runtime"/*.so "$out/lib/"
    break
  fi
done
test -f "$out/lib/libswiftCore.so" || { echo "Swift runtime missing" >&2; exit 1; }
cat > "$out/run.sh" <<'RUN'
#!/usr/bin/env bash
here="$(cd "$(dirname "$0")" && pwd)"
export LD_LIBRARY_PATH="$here/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$here/shaker" "$@"
RUN
chmod +x "$out/run.sh"
du -sh "$out"
