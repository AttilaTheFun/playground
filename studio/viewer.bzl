"""Build the standalone viewer and the runtime used by site exports."""

def _build(ctx):
    output = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run_shell(
        inputs = [ctx.file.site, ctx.file._script, ctx.file._license],
        outputs = [output],
        arguments = [ctx.file._script.path, ctx.file.site.path, output.path, ctx.file._license.path],
        command = 'python3 "$1" "$2" "$3" "$4"',
    )
    return [DefaultInfo(files = depset([output]))]

viewer_site = rule(
    implementation = _build,
    attrs = {
        "site": attr.label(allow_single_file = True, mandatory = True),
        "_script": attr.label(default = ":viewer.py", allow_single_file = True),
        "_license": attr.label(default = "//:LICENSE", allow_single_file = True),
    },
)
