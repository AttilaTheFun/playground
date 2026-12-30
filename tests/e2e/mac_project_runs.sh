#!/bin/bash
# Run from any directory on a Mac with Swift installed. No app, UI or Keychain access.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/shaker-project-runs.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 6 -parse-as-library -module-cache-path "$work/modules" \
    shared/app/ProjectBuilds.swift apple/host/AppleRunIdentity.swift \
    tests/e2e/MacProjectRuns.swift -o "$work/check"
XDG_CONFIG_HOME="$work/preferences" "$work/check" "$work"
