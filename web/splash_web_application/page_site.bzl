"""A static site of one page, for combine_sites."""

def _page_site_impl(ctx):
    out = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run_shell(
        inputs = [ctx.file.page],
        outputs = [out],
        arguments = [ctx.file.page.path, out.path],
        command = 'cp "$1" "$2/index.html"',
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
    },
    doc = "A site directory whose index.html is `page`.",
)
