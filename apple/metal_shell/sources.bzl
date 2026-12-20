"""Build the portable shell from the same SwiftPM sources as the native shell."""

_Sources = provider(fields = ["files"])

def _follow(ctx):
    # Only follow product and minimum-OS wrappers, never library imports.
    return [] if ctx.rule.qualified_kind.rule_name == "swift_library" else ["deps"]

def _collect(_target, ctx):
    if ctx.rule.kind == "swift_library":
        return [_Sources(files = depset(ctx.rule.files.srcs))]
    return [_Sources(files = depset(transitive = [
        dep[_Sources].files
        for dep in getattr(ctx.rule.attr, "deps", [])
        if _Sources in dep
    ]))]

_package_sources = aspect(
    implementation = _collect,
    attr_aspects = _follow,
)

def _sources_impl(ctx):
    files = ctx.attr.product[_Sources].files
    if not files:
        fail("No sources for {}".format(ctx.attr.product.label))
    expected = "Sources/" + ctx.attr.product.label.name + "/"
    for source in files.to_list():
        if not (source.is_source and source.owner.name.startswith(expected) and source.extension == "swift"):
            fail("Unexpected source for {}: {}".format(ctx.attr.product.label, source.short_path))
    return [DefaultInfo(files = files)]

package_sources = rule(
    implementation = _sources_impl,
    attrs = {"product": attr.label(mandatory = True, aspects = [_package_sources])},
)
