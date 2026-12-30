"""Build the pinned browser reactor from source with Shaker's WASI toolchain."""

def _browser_reactor_impl(ctx):
    tools = ctx.files.toolchain
    swiftc = [f for f in tools if f.path.endswith("/usr/bin/swiftc")][0]
    sdk = [f.dirname for f in tools if f.path.endswith("/wasm32-unknown-wasip1/swift-sdk.json")][0]
    out = ctx.actions.declare_file(ctx.label.name + "_output/ftls.wasm")
    ctx.actions.run(
        executable = ctx.executable.builder,
        inputs = ctx.files.srcs + tools,
        arguments = [
            "--swiftc", swiftc.path,
            "--sdk", sdk,
            "--output", out.path,
        ] + [f.path for f in ctx.files.srcs],
        outputs = [out],
        mnemonic = "ShakerBrowserCompile",
        progress_message = "Building FTLS for the Shaker player",
    )
    return [DefaultInfo(files = depset([out]))]

browser_reactor = rule(
    implementation = _browser_reactor_impl,
    attrs = {
        "builder": attr.label(executable = True, cfg = "exec", mandatory = True),
        "srcs": attr.label_list(allow_files = [".swift"]),
        "toolchain": attr.label(mandatory = True),
    },
)

def _player_pages_impl(ctx):
    out = ctx.actions.declare_directory(ctx.label.name)
    ctx.actions.run(
        executable = ctx.executable.builder,
        inputs = ctx.files.srcs + ctx.files.retained_pins + ctx.files.retained_reactors + [
            ctx.file.reactor,
            ctx.file.ftls_license,
            ctx.file.manifest,
        ],
        arguments = [
            "--output", out.path,
            "--reactor", ctx.file.reactor.path,
            "--ftls-license", ctx.file.ftls_license.path,
            "--manifest", ctx.file.manifest.path,
        ] + ["--retained-pin=" + f.path for f in ctx.files.retained_pins] +
            ["--retained-reactor=" + f.path for f in ctx.files.retained_reactors] +
            [f.path for f in ctx.files.srcs],
        outputs = [out],
        mnemonic = "ShakerPlayerPages",
        progress_message = "Checking the Shaker player and its pinned compiler",
    )
    return [DefaultInfo(files = depset([out]))]

player_pages = rule(
    implementation = _player_pages_impl,
    attrs = {
        "builder": attr.label(executable = True, cfg = "exec", mandatory = True),
        "srcs": attr.label_list(allow_files = True),
        "ftls_license": attr.label(allow_single_file = True, mandatory = True),
        "manifest": attr.label(allow_single_file = True, mandatory = True),
        "reactor": attr.label(allow_single_file = True, mandatory = True),
        "retained_pins": attr.label_list(allow_files = True, mandatory = True),
        "retained_reactors": attr.label_list(allow_files = True, mandatory = True),
    },
)

def _site_with_player_impl(ctx):
    output = ctx.actions.declare_directory(ctx.label.name)
    inputs = [ctx.file.site, ctx.file.manifest]
    args = ctx.actions.args()
    args.add("--site", ctx.file.site.path)
    args.add("--output", output.path)
    args.add("--manifest", ctx.file.manifest)
    if ctx.file.player:
        args.add("--player", ctx.file.player.path)
        inputs.append(ctx.file.player)
    ctx.actions.run(
        executable = ctx.executable._builder,
        inputs = inputs,
        outputs = [output],
        arguments = [args],
        mnemonic = "ShakerSite",
        progress_message = "Checking the complete Shaker site",
    )
    return [DefaultInfo(files = depset([output]))]

site_with_player = rule(
    implementation = _site_with_player_impl,
    attrs = {
        "site": attr.label(allow_single_file = True, mandatory = True),
        "player": attr.label(allow_single_file = True),
        "manifest": attr.label(allow_single_file = True, default = "//tools/shaker_game:pages.sha256"),
        "_builder": attr.label(executable = True, cfg = "exec", default = "//tools/shaker_game:combine_player"),
    },
)
