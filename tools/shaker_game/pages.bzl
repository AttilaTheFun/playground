"""Build the pinned browser reactor from source with Shaker's WASI toolchain."""

def _browser_reactor_impl(ctx):
    tools = ctx.files.toolchain
    swiftc = [f for f in tools if f.path.endswith("/usr/bin/swiftc")][0]
    sdk = [f.dirname for f in tools if f.path.endswith("/wasm32-unknown-wasip1/swift-sdk.json")][0]
    out = ctx.actions.declare_file("reactor/ftls.wasm")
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
        inputs = ctx.files.srcs + [ctx.file.reactor, ctx.file.ftls_license, ctx.file.manifest],
        arguments = [
            "--output", out.path,
            "--reactor", ctx.file.reactor.path,
            "--ftls-license", ctx.file.ftls_license.path,
            "--manifest", ctx.file.manifest.path,
        ] + [f.path for f in ctx.files.srcs],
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
    },
)
