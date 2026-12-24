"""A small static site, for combine_sites."""

def _page_site_impl(ctx):
    out = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run_shell(
        inputs = [ctx.file.page] + [target.files.to_list()[0] for target in ctx.attr.files],
        outputs = [out],
        arguments = [out.path, ctx.file.page.path, "index.html"] + [
            argument
            for target, name in ctx.attr.files.items()
            for argument in (target.files.to_list()[0].path, name)
        ],
        command = 'out="$1"; shift; while [ $# -gt 0 ]; do cp "$1" "$out/$2" || exit 1; shift 2; done',
        mnemonic = "PageSite",
    )
    return [DefaultInfo(files = depset([out]))]

page_site = rule(
    implementation = _page_site_impl,
    attrs = {
        "page": attr.label(
            allow_single_file = [".html"],
            mandatory = True,
            doc = "The page, the site's index.html.",
        ),
        "files": attr.label_keyed_string_dict(
            allow_files = True,
            doc = "Other files (one each) and their names in the site.",
        ),
    },
    doc = "A site directory whose index.html is `page`, with `files` beside it.",
)
