#!/usr/bin/env bash
# Runs Shaker on this Linux desktop (`bazel run`): the swift.org
# toolchain links the Swift runtime with a runfiles-relative RUNPATH that
# doesn't resolve from here, so LD_LIBRARY_PATH names it, and RUNFILES_DIR
# tells the app where its files (the loader) are.
set -euo pipefail
RUNFILES="${RUNFILES_DIR:-${0}.runfiles}"
RUNFILES="$(cd "${RUNFILES}" && pwd)"
REAL="${RUNFILES}/_main/linux/shaker_linux_application/shaker_linux_application_bin"
output_base="$(readlink -f "${REAL}")"
output_base="${output_base%%/execroot/*}"
# Bazel can symlink the whole Swift repository into its shared cache.
for runtime in "$output_base"/external/rules_swift++swift+swift_toolchain_ubuntu*/usr/lib/swift/linux; do
  if [[ -f "$runtime/libswiftCore.so" ]]; then
    export LD_LIBRARY_PATH="$runtime${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
    break
  fi
done
export RUNFILES_DIR="${RUNFILES}"
exec "${REAL}" "$@"
