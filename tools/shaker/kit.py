"""Build a portable chat kit from matching local Shaker and viewer builds."""
import argparse
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shaker", type=Path, required=True)
    parser.add_argument("--player", type=Path, required=True)
    parser.add_argument("-o", "--output", type=Path, required=True)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    files = {
        "agent-kit.md": repo / "docs/agent-kit.md",
        "LICENSE": repo / "LICENSE",
        "website.py": repo / "tools/shaker/website.py",
        "player.zip": args.player,
    }
    with tempfile.TemporaryDirectory() as work:
        for name, template in [("vase", "countertop"), ("watch", "watch"), ("lounge", "livingRoom")]:
            scene = Path(work) / (name + ".shaker")
            subprocess.run([args.shaker.resolve(), "create", template, "-o", scene], check=True,
                           stdout=subprocess.DEVNULL)
            files[scene.name] = scene
        with ZipFile(args.output, "x") as kit:
            for name, source in files.items():
                info = ZipInfo(name)
                info.external_attr = 0o100644 << 16
                info.compress_type = ZIP_DEFLATED
                kit.writestr(info, source.read_bytes())


if __name__ == "__main__":
    main()
