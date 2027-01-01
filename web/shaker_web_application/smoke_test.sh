#!/bin/bash
# See BUILD.bazel: dev compile server + headless Chrome drive of the host hook.
set -uo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"  # node, python3 (bazel scrubs PATH)
SITE="$1"; SDK="$2"; SERVER="$3"; EVAL="$4"
# The toolchain repos live in bazel's output base — derive it from where the
# test runs (<output_base>/execroot/…; HOME is sandboxed under bazel test).
OUTPUT_BASE="${ISO_OUTPUT_BASE:-${PWD%%/execroot/*}}"
PORT=$((8100 + RANDOM % 500))
LOG="${TEST_UNDECLARED_OUTPUTS_DIR:-/tmp}/dev_compile_server.log"
python3 "$SERVER" --site "$SITE" --sdk "$SDK" --output-base "$OUTPUT_BASE" --port "$PORT" >"$LOG" 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null' EXIT
sleep 2
SOURCE="$(unzip -p "$SITE/assets/Examples.zip" Sources/LivingTypography/LivingTypography.swift | base64 | tr -d '\n')" || exit 1
[[ -n "$SOURCE" ]] || exit 1

# Default DOM, or require a WebGPU project with --test_env=SHAKER_WEBGPU=1.
QUERY=""
if [[ "${SHAKER_WEBGPU:-}" == 1 ]]; then QUERY="?projectRenderer=webGPU"; fi
RESULT="$(node "$EVAL" "http://127.0.0.1:$PORT/$QUERY" 10 "window.exampleSource='$SOURCE'; $(cat "$5")")" || exit 1
echo "$RESULT"
[[ "$RESULT" == "Typography passed" ]] || exit 1
