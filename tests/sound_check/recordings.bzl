"""CC0 instrument recordings for the standalone reconstruction check."""

def _fetch(ctx):
    root = ctx.getenv("SHAKER_SOUND_CHECK_DIR", "")
    if root and not root.startswith("/"):
        fail("SHAKER_SOUND_CHECK_DIR must be an absolute path")
    paths = {}
    hashes = {}
    for line in ctx.read(ctx.attr.manifest).strip().split("\n"):
        group, instrument, digest, source = line.split("\t")
        path = "%s/%s.wav" % (group, instrument)
        if group not in ["train", "test", "confirm"] or not instrument.isalpha():
            fail("Invalid recording name: " + path)
        if len(digest) != 64 or not all([c in "0123456789abcdef" for c in digest.elems()]):
            fail("Invalid SHA-256 for " + path)
        if path in paths or digest in hashes or not source.startswith("https://raw.githubusercontent.com/"):
            fail("Expected distinct GitHub recordings: " + path)
        paths[path] = True
        hashes[digest] = True
        if root:
            # Read the chosen file even if the repository cache holds the
            # remote version. The test verifies the staged bytes in both modes.
            recording = ctx.path(root + "/" + path)
            if not recording.exists:
                fail("Missing sound_check recording: " + str(recording))
            ctx.watch(recording)
            ctx.symlink(recording, path)
        else:
            result = ctx.download(url = source, sha256 = digest, output = path, allow_fail = True)
            if not result.success:
                fail("Could not fetch and verify sound_check recording %s from %s" % (path, source))

    ctx.file("BUILD.bazel", """
filegroup(
    name = "recordings",
    testonly = True,
    srcs = glob(["*/*.wav"]),
    visibility = ["//visibility:public"],
)
""")

sound_samples = repository_rule(
    implementation = _fetch,
    attrs = {
        "manifest": attr.label(default = "//tools/sound_check:Instruments.tsv", allow_single_file = True),
    },
)

def _recordings_impl(ctx):
    # Give the test stable runfile names independent of the Bzlmod repo name.
    links = {}
    for file in ctx.files.srcs:
        group = file.dirname.split("/")[-1]
        links["tests/sound_check/recordings/%s/%s" % (group, file.basename)] = file
    return [DefaultInfo(runfiles = ctx.runfiles(symlinks = links))]

recordings = rule(
    implementation = _recordings_impl,
    attrs = {"srcs": attr.label_list(allow_files = [".wav"])},
)
