"""Keep the Studio SDK separate from the SwiftUI project SDK on macOS."""

def _scene_resources_impl(ctx):
    # rules_apple flattens the outermost directory into Resources. Nest the
    # SDK one level deeper to preserve its own manifest, modules and archives.
    output = ctx.actions.declare_directory(ctx.label.name)
    sdk = ctx.file.sdk
    ctx.actions.run_shell(
        inputs = [sdk],
        outputs = [output],
        arguments = [sdk.path, output.path],
        command = 'mkdir -p "$2/scene_sdk" && cp -RL "$1/." "$2/scene_sdk/"',
    )
    return [DefaultInfo(files = depset([output]))]

scene_resources = rule(
    implementation = _scene_resources_impl,
    attrs = {"sdk": attr.label(allow_single_file = True, mandatory = True)},
)
