"""Assemble from the standalone Isomer target, never from the user's editor."""
import pathlib
import sys
import zipfile

source, site, license_file = map(pathlib.Path, sys.argv[1:])
if not (source / "IsomerThirdPartyNotices.txt").is_file():
    raise ValueError("Viewer requires the runtime and third-party notices")
site.mkdir(exist_ok=True)
with zipfile.ZipFile(site / "player.zip", "w") as bundle:
    for file in sorted(source.rglob("*")) + [license_file]:
        if not file.is_file():
            continue
        name = file.relative_to(source).as_posix() if file != license_file else "Shaker-LICENSE.txt"
        data = file.read_bytes()
        if name == "index.html":
            # Only change the mode on the HTML element. The stylesheet also
            # uses data-player="studio" to exempt the source editor from touch rules.
            marker = b'<html lang="en" data-player="studio">'
            if marker not in data:
                raise ValueError("Missing editor mode")
            data = data.replace(marker, marker.replace(b"studio", b"preview"), 1)
            data = data.replace(b"Shaker Studio", b"Shaker Viewer")
        dest = site / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
        if name == "index.html":
            data = data.replace(b'data-player="preview"', b'data-player="published"', 1)
        info = zipfile.ZipInfo(name)
        info.external_attr = 0o100644 << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        bundle.writestr(info, data)
