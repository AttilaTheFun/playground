"""Fetch just the Swift libraries corresponding to the player reactor."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

def _compiler(ctx):
    pin = json.decode(ctx.read(Label("//:web/remix/ftls.json")))
    http_archive(
        name = "shaker_ftls",
        build_file = Label("//tools/shaker_game:BUILD.ftls.bazel"),
        sha256 = pin["archiveSHA256"],
        strip_prefix = "ftls-" + pin["revision"],
        type = "tar.gz",
        url = "https://codeload.github.com/AttilaTheFun/ftls/tar.gz/" + pin["revision"],
    )

compiler = module_extension(implementation = _compiler)
