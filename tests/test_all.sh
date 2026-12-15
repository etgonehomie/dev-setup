#!/bin/bash
set -euo pipefail

bash tests/test_main_sh.sh
bash tests/test_ansible.sh
if command -v python3 >/dev/null 2>&1; then
  python3 tests/test_ansible_backups.py
  python3 tests/test_ansible_homebrew.py
else
  echo "Skipping Ansible backup tests: python3 is not installed"
fi
bash tests/test_zshrc.sh
bash tests/test_idempotency_sandbox.sh
