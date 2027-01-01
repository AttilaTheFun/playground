"""Run the production sound_check in tests without changing the test build mode."""

def _opt_impl(_settings, _attr):
    return {"//command_line_option:compilation_mode": "opt"}

_opt = transition(
    implementation = _opt_impl,
    inputs = [],
    outputs = ["//command_line_option:compilation_mode"],
)

def _benchmark_impl(ctx):
    # Preserve the original executable's runfile path and runtime libraries.
    checker = ctx.attr.checker[DefaultInfo]
    return [DefaultInfo(files = checker.files, runfiles = checker.default_runfiles)]

benchmark = rule(
    implementation = _benchmark_impl,
    cfg = _opt,
    attrs = {
        "checker": attr.label(mandatory = True),
        "_allowlist_function_transition": attr.label(
            default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
        ),
    },
)
