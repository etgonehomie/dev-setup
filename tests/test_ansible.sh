#!/bin/bash
# TDD-style structural tests for Ansible wiring.
# Run with: bash tests/test_ansible.sh

set -euo pipefail
source tests/test_lib.sh

echo ""
echo "=== Ansible Wiring Tests ==="
echo ""

echo "[1] main playbook includes expected child playbooks"
assert_grep "imports homebrew-config" 'ansible/homebrew-config.yml' main.yml
assert_grep "imports terminal-config" 'ansible/terminal-config.yml' main.yml
assert_grep "imports git-config" 'ansible/git-config.yml' main.yml
assert_grep "imports brew prefix detection" 'ansible/define-brew-prefix.yml' main.yml
assert_grep "imports cleanup" 'ansible/cleanup.yml' main.yml
homebrew_line="$(grep -n 'ansible/homebrew-config.yml' main.yml | head -n 1 | cut -d: -f1)"
terminal_line="$(grep -n 'ansible/terminal-config.yml' main.yml | head -n 1 | cut -d: -f1)"
assert_true "homebrew-config runs before terminal-config" test "${homebrew_line}" -lt "${terminal_line}"

echo "[2] homebrew config is selection-driven"
assert_grep "uses selected formula csv" 'selected_formulae_csv' ansible/homebrew-config.yml
assert_grep "uses selected cask csv" 'selected_casks_csv' ansible/homebrew-config.yml
assert_grep "cask installs support sudo_password via ansible_become_password" 'sudo_password:.*ansible_become_password' ansible/homebrew-config.yml
assert_grep "cask failures are non-blocking" 'ignore_errors: true' ansible/homebrew-config.yml
assert_grep "ensures Hack Nerd Font cask when needed" 'name: font-hack-nerd-font' ansible/homebrew-config.yml
assert_grep "clears blocking oh-my-posh themes dir before link" 'share/oh-my-posh/themes' ansible/homebrew-config.yml
assert_grep "ensures oh-my-posh is linked" 'state: linked' ansible/homebrew-config.yml
assert_not_grep "does not tap deprecated cask fonts repository" 'homebrew/cask-fonts' ansible/homebrew-config.yml

echo "[3] dotfile overwrite strategy exists"
assert_grep "terminal config has overwrite mode" 'dotfiles_overwrite_mode' ansible/terminal-config.yml
assert_grep "terminal config has backups" 'dotfiles_backup_dir' ansible/terminal-config.yml
assert_grep "git config has overwrite mode" 'dotfiles_overwrite_mode' ansible/git-config.yml
assert_grep "git config has backups" 'dotfiles_backup_dir' ansible/git-config.yml

echo "[4] cleanup is opt-in"
assert_grep "cleanup_cache guard exists" 'cleanup_cache' ansible/cleanup.yml

echo "[5] YAML syntax validation"
if command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" >/dev/null 2>&1; then
  for f in main.yml ansible/*.yml; do
    if python3 -c "import sys,yaml; yaml.safe_load(open(sys.argv[1]))" "$f" >/dev/null 2>&1; then
      pass "${f} is valid YAML"
    else
      fail "${f} is invalid YAML"
    fi
  done
else
  pass "PyYAML not installed; YAML syntax test skipped"
fi

print_results_and_exit
