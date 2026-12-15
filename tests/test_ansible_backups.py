"""Verify dotfile backups work without top-level Ansible facts."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("ansible-playbook"), "ansible-playbook is not installed")
class AnsibleBackupTests(unittest.TestCase):
    def test_overwrite_backups_without_injected_facts(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / "home"
            home.mkdir()
            files = {
                ".config/git/.gitconfig": "git config",
                ".config/git/.gitignore_global": "gitignore",
                ".zshenv": "zshenv",
                ".zshrc": "zshrc",
                ".wezterm.lua": "wezterm",
            }
            for name, contents in files.items():
                path = home / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(contents)

            env = os.environ.copy()
            env.update(
                HOME=str(home),
                ANSIBLE_INJECT_FACT_VARS="false",
                ANSIBLE_LOCAL_TEMP=str(Path(tmp) / "ansible-local"),
                ANSIBLE_REMOTE_TEMP=str(Path(tmp) / "ansible-remote"),
            )
            extra_vars = json.dumps(
                {
                    "root_dir": str(ROOT),
                    "brew_prefix": str(Path(tmp) / "brew"),
                    "dotfiles_overwrite_mode": "always",
                }
            )
            for playbook in ("git-config.yml", "terminal-config.yml"):
                result = subprocess.run(
                    [
                        "ansible-playbook",
                        "-i",
                        "localhost,",
                        "-c",
                        "local",
                        str(ROOT / "ansible" / playbook),
                        "-e",
                        extra_vars,
                    ],
                    cwd=ROOT,
                    env=env,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

            backup_dir = home / ".config/dev-setup/backups"
            for name, contents in files.items():
                with self.subTest(name=name):
                    filename = Path(name).name
                    backups = list(backup_dir.glob(f"{filename}.*.bak"))
                    self.assertEqual(len(backups), 1)
                    self.assertRegex(backups[0].name, rf"^{re.escape(filename)}\.\d+\.bak$")
                    self.assertEqual(backups[0].read_text(), contents)


if __name__ == "__main__":
    unittest.main()
