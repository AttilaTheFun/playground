#!/bin/bash
# See BUILD.bazel.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"  # node (bazel scrubs PATH)
exec node "$@"
