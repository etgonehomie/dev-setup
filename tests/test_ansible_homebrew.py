"""Exercise Homebrew recovery with isolated formula and cask mocks."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("ansible-playbook"), "ansible-playbook is not installed")
class HomebrewLinkTests(unittest.TestCase):
    def test_installed_formula_is_relinked_on_subsequent_runs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home = root / "home"
            prefix = root / "brew"
            library = root / "library"
            for directory in (home, prefix / "bin", prefix / "share", prefix / "var/homebrew/linked", library):
                directory.mkdir(parents=True)

            installed = root / "installed"
            log = root / "module.log"
            installed_wezterm = root / "installed-wezterm"
            cask_log = root / "cask.log"
            wezterm_app = root / "WezTerm.app"
            brew = prefix / "bin/brew"
            brew.write_text(
                '#!/bin/sh\n'
                'case "$1 $2 $3" in\n'
                '  "list --formula -1") [ ! -f "$MOCK_INSTALLED" ] || echo oh-my-posh ;;\n'
                '  "list --cask -1") [ ! -f "$MOCK_WEZTERM" ] || echo wezterm ;;\n'
                '  *) exit 2 ;;\n'
                'esac\n'
            )
            brew.chmod(0o755)
            (library / "homebrew.py").write_text(
                """#!/usr/bin/python
from ansible.module_utils.basic import AnsibleModule
import os

module = AnsibleModule(
    argument_spec={"name": {"type": "str"}, "state": {"type": "str"}, "path": {"type": "str"}},
    supports_check_mode=True,
)
state = module.params["state"]
if module.params["name"] == "broken":
    module.fail_json(msg="simulated later installation failure")
with open(os.environ["MOCK_LOG"], "a") as log:
    log.write(state + "\\n")
if not module.check_mode:
    if state == "present":
        open(os.environ["MOCK_INSTALLED"], "a").close()
    elif state == "linked":
        target = os.path.join(os.environ["MOCK_PREFIX"], "posh-binary")
        open(target, "a").close()
        os.symlink(target, os.path.join(os.environ["MOCK_PREFIX"], "bin", "oh-my-posh"))
        os.symlink(target, os.path.join(os.environ["MOCK_PREFIX"], "var", "homebrew", "linked", "oh-my-posh"))
module.exit_json(changed=not module.check_mode)
"""
            )
            (library / "homebrew_cask.py").write_text(
                """#!/usr/bin/python
from ansible.module_utils.basic import AnsibleModule
import os

module = AnsibleModule(
    argument_spec={"name": {"type": "str"}, "state": {"type": "str"}, "path": {"type": "str"}, "sudo_password": {"type": "str", "no_log": True}},
    supports_check_mode=True,
)
if not module.check_mode:
    with open(os.environ["MOCK_CASK_LOG"], "a") as log:
        log.write(module.params["name"] + "\\n")
module.exit_json(changed=not module.check_mode)
"""
            )
            env = os.environ.copy()
            env.update(
                HOME=str(home),
                ANSIBLE_LIBRARY=str(library),
                ANSIBLE_LOCAL_TEMP=str(root / "ansible-local"),
                ANSIBLE_REMOTE_TEMP=str(root / "ansible-remote"),
                MOCK_INSTALLED=str(installed),
                MOCK_LOG=str(log),
                MOCK_PREFIX=str(prefix),
                MOCK_WEZTERM=str(installed_wezterm),
                MOCK_CASK_LOG=str(cask_log),
            )

            def run(selected="", casks="", check=False, expect_failure=False):
                command = [
                    "ansible-playbook", "-i", "localhost,", "-c", "local",
                    str(ROOT / "ansible/homebrew-config.yml"),
                    "-e", json.dumps({
                        "brew_prefix": str(prefix),
                        "selected_formulae_csv": selected,
                        "selected_casks_csv": casks,
                        "wezterm_app_paths": [str(wezterm_app)],
                    }),
                ]
                if check:
                    command.append("--check")
                result = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)
                if expect_failure:
                    self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertIn("simulated later installation failure", result.stdout)
                else:
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

            themes = prefix / "share/oh-my-posh/themes"
            themes.mkdir(parents=True)
            (themes / "custom.toml").write_text("custom theme")
            installed.touch()

            run(check=True)
            self.assertTrue((themes / "custom.toml").exists())
            self.assertFalse(log.exists())

            run(selected="broken", expect_failure=True)
            self.assertTrue((prefix / "bin/oh-my-posh").is_symlink())
            backups = list((home / ".config/dev-setup/backups").glob("oh-my-posh-themes.*/custom.toml"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_text(), "custom theme")
            self.assertEqual(log.read_text().splitlines(), ["linked"])

            run()
            self.assertEqual(log.read_text().splitlines(), ["linked"])

            (prefix / "bin/oh-my-posh").unlink()
            (prefix / "var/homebrew/linked/oh-my-posh").unlink()
            installed.unlink()
            run()
            self.assertEqual(log.read_text().splitlines(), ["linked"])

            run(selected="oh-my-posh")
            self.assertTrue((prefix / "bin/oh-my-posh").is_symlink())
            self.assertEqual(log.read_text().splitlines(), ["linked", "present", "linked"])
            self.assertFalse(cask_log.exists())

            run(casks="wezterm")
            self.assertEqual(cask_log.read_text().splitlines(), ["font-hack-nerd-font", "wezterm"])
            cask_log.unlink()

            installed_wezterm.touch()
            run()
            self.assertEqual(cask_log.read_text().splitlines(), ["font-hack-nerd-font"])
            cask_log.unlink()

            installed_wezterm.unlink()
            wezterm_app.mkdir()
            run()
            self.assertEqual(cask_log.read_text().splitlines(), ["font-hack-nerd-font"])


if __name__ == "__main__":
    unittest.main()
