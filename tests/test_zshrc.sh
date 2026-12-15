#!/bin/bash
# Focused safety tests for zshrc dotfile.
# Run with: bash tests/test_zshrc.sh

set -euo pipefail
source tests/test_lib.sh

ZSHRC="dotfiles/terminal/.zshrc"

echo ""
echo "=== zshrc Safety Tests ==="
echo ""

echo "[1] zshrc exists and is valid zsh syntax"
assert_true "dotfiles/terminal/.zshrc exists" test -f "${ZSHRC}"
if command -v zsh >/dev/null 2>&1; then
  assert_true "zsh -n passes" zsh -n "${ZSHRC}"
else
  pass "zsh not installed; syntax check skipped"
fi

echo "[2] zsh version guard exists"
assert_grep "ZSH guard is present" '\[\[ -n "\$ZSH_VERSION" \]\] || return' "${ZSHRC}"

echo "[3] no deprecated ansible_env in dotfiles"
assert_true "dotfiles contain no ansible_env references" bash -lc "! grep -rq 'ansible_env' dotfiles/"

echo "[4] optional prompt and Homebrew PATH"
if command -v zsh >/dev/null 2>&1; then
  tmp_dir="$(mktemp -d)"
  mkdir -p "${tmp_dir}/brew/bin" "${tmp_dir}/home"
  trap 'rm -f "${tmp_dir}/brew/bin/brew" "${tmp_dir}/brew/bin/oh-my-posh" "${tmp_dir}/zshrc" "${tmp_dir}/called" "${tmp_dir}/output"; rmdir "${tmp_dir}/brew/bin" "${tmp_dir}/brew" "${tmp_dir}/home" "${tmp_dir}"' EXIT
  sed -e "s|/opt/homebrew|${tmp_dir}/brew|g" -e "s|/usr/local|${tmp_dir}/missing|g" "${ZSHRC}" > "${tmp_dir}/zshrc"
  cat > "${tmp_dir}/brew/bin/brew" <<'EOF'
#!/bin/sh
printf 'export PATH="%s/bin:$PATH"\n' "$MOCK_BREW_PREFIX"
EOF
  chmod +x "${tmp_dir}/brew/bin/brew"

  run_zshrc() {
    env -i HOME="${tmp_dir}/home" PATH=/usr/bin:/bin \
      HOMEBREW_PREFIX="${tmp_dir}/brew" MOCK_BREW_PREFIX="${tmp_dir}/brew" \
      TERM_PROGRAM="$1" MARKER="${tmp_dir}/called" \
      zsh -f -i -c 'source "$1"' zsh "${tmp_dir}/zshrc" > "${tmp_dir}/output" 2>&1
  }

  assert_true "missing prompt does not break shell startup" run_zshrc WezTerm
  assert_grep "missing prompt reports how to install it" 'brew install oh-my-posh' "${tmp_dir}/output"
  assert_true "Apple Terminal starts without prompt" run_zshrc Apple_Terminal
  assert_not_grep "Apple Terminal does not warn about optional prompt" 'Oh My Posh not found' "${tmp_dir}/output"

  cat > "${tmp_dir}/brew/bin/oh-my-posh" <<'EOF'
#!/bin/sh
touch "$MARKER"
EOF
  chmod +x "${tmp_dir}/brew/bin/oh-my-posh"
  assert_true "installed prompt starts with an existing HOMEBREW_PREFIX" run_zshrc WezTerm
  assert_true "Homebrew PATH allows prompt initialization" test -f "${tmp_dir}/called"
  assert_not_grep "installed prompt produces no missing warning" 'Oh My Posh not found' "${tmp_dir}/output"
fi

print_results_and_exit
