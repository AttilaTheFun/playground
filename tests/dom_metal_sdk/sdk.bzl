"""Build the web SDK's SwiftUI with the property-wrapper form of State."""

_COPTS = str(Label("@rules_swift//swift:per_module_swiftcopt"))

# Only Isomer sees @swiftpkg_isomer in its repository mapping. The pinned
# SwiftPM extension creates this target for the package's core UI module.
_CORE = Label("@@rules_swift_package_manager++swift_deps+swiftpkg_isomer//:IsomerSwiftUICore.rspm.__impl")

def _configure(settings, _attr):
    return {_COPTS: settings[_COPTS] + [str(_CORE) + "=-DISOMER_NO_SWIFTUI_MACROS"]}

_sdk = transition(
    implementation = _configure,
    inputs = [_COPTS],
    outputs = [_COPTS],
)

def _compiler_sdk_impl(ctx):
    sdk = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.symlink(output = sdk, target_file = ctx.file.src)
    return [DefaultInfo(files = depset([sdk]))]

compiler_sdk = rule(
    implementation = _compiler_sdk_impl,
    attrs = {
        "src": attr.label(cfg = _sdk, allow_single_file = True, mandatory = True),
        "_allowlist_function_transition": attr.label(
            default = "@bazel_tools//tools/allowlists/function_transition_allowlist",
        ),
    },
)
