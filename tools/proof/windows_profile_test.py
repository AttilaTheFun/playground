"""Exercise the Windows launcher locally without starting a VM."""
import re
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import proof


class WindowsProfileTest(unittest.TestCase):
    def test_uploads_processes_and_profiles_are_private_to_one_run(self):
        remote = []
        uploads = {}

        def copy(_, local, destination):
            uploads[destination] = Path(local).read_text() if destination.endswith((".cmd", ".ps1")) else ""

        def command(_, script, check=True):
            remote.append(script)
            return SimpleNamespace(stdout="0 0 320 200")

        with patch.multiple(proof, lease=Mock(), release=Mock(), ssh=command, scp=copy,
                            machine_shot=Mock(), crop=Mock(), time=Mock(), shoot_shaker=Mock()):
            proof.windows(SimpleNamespace(version="test"), {"source": "shaker-src.tgz"})

        commands = "\n".join(remote)
        token = re.search(r"C:\\proof\\([A-F0-9-]{36})", commands)[1]
        run = "C:/proof/" + token
        self.assertTrue(all(path.startswith(run + "/") for path in uploads))
        launcher = uploads[run + "/run.ps1"]
        self.assertIn(f"$env:SHAKER_DISPOSABLE_WINDOWS_PROOF = '{token}'", launcher)
        self.assertIn(f"$env:USERPROFILE = 'C:\\proof\\{token}\\profile'", launcher)
        self.assertIn(f"ShakerProof-{token}", commands)
        self.assertIn(f"$_.Path -in @('C:\\proof\\{token}\\app\\shaker.exe'", commands)
        self.assertIn("shared\\app\\Examples.zip", commands)
        self.assertNotIn("$env:LOCALAPPDATA\\shaker", commands)
        self.assertNotIn("Remove-Item -Recurse", commands)
        self.assertNotIn("Stop-Process -Name", commands)
        self.assertNotIn("/MIR", commands)


if __name__ == "__main__":
    unittest.main()
