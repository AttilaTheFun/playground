"""Fetch just the Swift libraries corresponding to the player reactor."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

def _archive(name, pin):
    http_archive(
        name = name,
        build_file = Label("//tools/shaker_game:BUILD.ftls.bazel"),
        sha256 = pin["archiveSHA256"],
        strip_prefix = "ftls-" + pin["revision"],
        type = "tar.gz",
        url = "https://codeload.github.com/AttilaTheFun/ftls/tar.gz/" + pin["revision"],
    )

def _compiler(ctx):
    _archive("shaker_ftls", json.decode(ctx.read(Label("//:web/remix/ftls.json"))))
    # Rebuild the compiler used by existing online exports from its original
    # inputs. A new deployment must not depend on the preceding site being up.
    _archive("shaker_ftls_068", json.decode(ctx.read(Label("//tools/shaker_game:ftls-068.json"))))
    _archive("shaker_ftls_069", json.decode(ctx.read(Label("//tools/shaker_game:ftls-069.json"))))

compiler = module_extension(implementation = _compiler)
