# Live function tests

On Linux, run `bazel test //:LiveFunctionTests` to exercise the editor’s scalar
function worker. The tests supply their own Swift function, input samples
and result bounds. No example package or graphical session is required.

The fixture takes four `Float` arguments and returns a single `Float`.
The editor checks two sample inputs before installing a candidate.
The suite verifies draft identity, Undo, superseded compilations,
runtime fallback, per-generation call counts and worker deadlines.
It also exercises a closed worker pipe in a separate process.

For the desktop editor and package tests, see the
[Mac editor check](../e2e/mac_editor.md). The
[packaged app checker](../../tools/signed_check) tests the compiler
worker and uses Accessibility for the editor, recovery and MCP checks.
See [desktop agent editing](../../docs/mac-agent.md) to try an edit by hand.
