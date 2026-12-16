#!/bin/bash
# TDD-style unit tests for main.sh helpers and CLI parsing.
# Run with: bash tests/test_main_sh.sh

set -euo pipefail
source tests/test_lib.sh

echo ""
echo "=== main.sh Unit Tests ==="
echo ""

TMP_HOME="$(mktemp -d)"
trap 'rm -rf "${TMP_HOME}"' EXIT
export HOME="${TMP_HOME}"
export DEV_SETUP_SOURCE_ONLY=true

source main.sh

echo "[1] script is sourceable and has no syntax errors"
assert_true "bash syntax passes" bash -n main.sh

echo "[2] append_unique dedupes correctly"
ARR=("a" "b")
if append_unique "c" "${ARR[@]}"; then
  pass "append_unique allows new value"
else
  fail "append_unique should allow new value"
fi
if append_unique "a" "${ARR[@]}"; then
  fail "append_unique should reject duplicate value"
else
  pass "append_unique rejects duplicate value"
fi

echo "[3] parse_csv_into_array trims values"
OUT=()
parse_csv_into_array " core,dev , productivity " OUT
if [[ "${#OUT[@]}" -eq 3 && "${OUT[0]}" == "core" && "${OUT[1]}" == "dev" && "${OUT[2]}" == "productivity" ]]; then
  pass "csv parsing trims values and preserves order"
else
  fail "csv parsing failed"
fi

echo "[4] group selection expands to package selection"
SELECTED_GROUPS=()
SELECTED_PACKAGE_IDS=()
GROUPS_CSV="core,local-ai"
PACKAGES_CSV=""
resolve_selection_from_flags
if [[ " ${SELECTED_PACKAGE_IDS[*]} " == *" curl "* && " ${SELECTED_PACKAGE_IDS[*]} " == *" ollama "* ]]; then
  pass "group expansion includes expected package IDs"
else
  fail "group expansion missing expected package IDs"
fi
if [[ " ${SELECTED_PACKAGE_IDS[*]} " != *" plocate "* ]]; then
  pass "core group excludes unavailable plocate formula"
else
  fail "core group should not include unavailable plocate formula"
fi

SELECTED_PACKAGE_IDS=("git" "plocate")
VARS_FILE="$(mktemp)"
build_ansible_vars_file "${VARS_FILE}"
assert_grep "existing selection retains valid formula" 'selected_formulae_csv: "git"' "${VARS_FILE}"
assert_not_grep "existing selection omits removed plocate formula" 'plocate' "${VARS_FILE}"
rm -f "${VARS_FILE}"

echo "[5] profile write/read roundtrip"
SELECTED_GROUPS=("core" "security")
SELECTED_PACKAGE_IDS=("curl" "tailscale")
DOTFILES_OVERWRITE_MODE="always"
save_profile "${HOME}/profile.yml"

GROUPS_CSV=""
PACKAGES_CSV=""
DOTFILES_OVERWRITE_MODE="never"
load_profile "${HOME}/profile.yml"

if [[ "${GROUPS_CSV}" == "core,security" && "${PACKAGES_CSV}" == "curl,tailscale" && "${DOTFILES_OVERWRITE_MODE}" == "always" ]]; then
  pass "profile roundtrip persists expected settings"
else
  fail "profile roundtrip mismatch"
fi

echo "[6] ansible vars file includes selection + modes"
SELECTED_GROUPS=("productivity")
SELECTED_PACKAGE_IDS=("vorssaint" "git")
DOTFILES_OVERWRITE_MODE="always"
DO_CLEANUP=true
DRY_RUN=true
VARS_FILE="$(mktemp)"
build_ansible_vars_file "${VARS_FILE}"
assert_grep "groups csv persisted" 'selected_groups_csv: "productivity"' "${VARS_FILE}"
assert_grep "formulae csv persisted" 'selected_formulae_csv: "git"' "${VARS_FILE}"
assert_grep "casks csv persisted" 'selected_casks_csv: "vorssaint"' "${VARS_FILE}"
assert_grep "dotfile overwrite mode persisted" 'dotfiles_overwrite_mode: "always"' "${VARS_FILE}"
assert_grep "cleanup mode persisted" 'cleanup_cache: true' "${VARS_FILE}"
assert_grep "dry-run mode persisted" 'dry_run_mode: true' "${VARS_FILE}"
rm -f "${VARS_FILE}"

echo "[7] catalog prereq check does not require yq before prereqs"
HAS_COMMAND_ORIG="$(declare -f has_command)"
has_command() { return 1; }
if ensure_catalog_prereqs; then
  pass "ensure_catalog_prereqs only validates catalog presence"
else
  fail "ensure_catalog_prereqs should not fail when yq is missing"
fi
if ( ensure_catalog_parser ); then
  fail "ensure_catalog_parser should fail when yq is missing"
else
  pass "ensure_catalog_parser fails without yq"
fi
eval "${HAS_COMMAND_ORIG}"

echo "[8] dry-run homebrew path update is non-mutating; normal mode is idempotent"
DRY_RUN=true
rm -f "${HOME}/.zprofile"
update_homebrew_paths
if [[ -f "${HOME}/.zprofile" ]]; then
  fail "dry-run should not create ~/.zprofile"
else
  pass "dry-run does not modify ~/.zprofile"
fi

DRY_RUN=false
update_homebrew_paths
update_homebrew_paths
if [[ -f "${HOME}/.zprofile" ]]; then
  pass "normal mode creates ~/.zprofile when needed"
else
  fail "normal mode should create ~/.zprofile"
fi
line_count="$(grep -c 'shellenv' "${HOME}/.zprofile" || true)"
if [[ "${line_count}" -eq 1 ]]; then
  pass "update_homebrew_paths is idempotent"
else
  fail "expected one shellenv line, found ${line_count}"
fi

echo "[9] catalog checks run after prereqs in main flow"
CALL_ORDER=()
parse_args() { :; }
ensure_state_dirs() { :; }
preflight_checks() { CALL_ORDER+=("preflight"); }
run_prerequisites() { CALL_ORDER+=("prereqs"); }
ensure_catalog_prereqs() { CALL_ORDER+=("catalog"); }
should_skip_step() { return 1; }
write_checkpoint() { :; }
resolve_selection_from_flags() { SELECTED_GROUPS=(); SELECTED_PACKAGE_IDS=("git"); }
ensure_rosetta_if_needed() { :; }
record_preinstalled() { :; }
start_sudo_keepalive() { :; }
run_ansible_pull() { :; }
write_report() { :; }
main
if [[ "${CALL_ORDER[*]}" == "preflight prereqs catalog" ]]; then
  pass "main runs catalog checks after prerequisites"
else
  fail "unexpected main call order: ${CALL_ORDER[*]}"
fi

echo "[10] parse_args rejects deprecated mac settings import flags"
source main.sh
if ( parse_args --import-mac-settings >/dev/null 2>&1 ); then
  fail "deprecated --import-mac-settings should fail"
else
  pass "deprecated --import-mac-settings is rejected"
fi

echo "[11] main flow no longer calls mac settings import step"
CALL_ORDER=()
parse_args() { :; }
ensure_state_dirs() { :; }
preflight_checks() { CALL_ORDER+=("preflight"); }
should_skip_step() { return 1; }
write_checkpoint() { :; }
apply_mac_settings_import() { CALL_ORDER+=("import"); }
run_prerequisites() { CALL_ORDER+=("prereqs"); }
ensure_catalog_prereqs() { CALL_ORDER+=("catalog"); }
load_profile() { :; }
ensure_catalog_parser() { CALL_ORDER+=("parser"); }
resolve_selection_from_flags() { :; }
run_wizard() { :; }
ensure_rosetta_if_needed() { :; }
record_preinstalled() { :; }
start_sudo_keepalive() { :; }
run_ansible_pull() { CALL_ORDER+=("ansible"); }
write_report() { :; }
main
if [[ " ${CALL_ORDER[*]} " != *" import "* ]]; then
  pass "main flow skips mac settings import"
else
  fail "main should not call mac settings import: ${CALL_ORDER[*]}"
fi

echo "[12] piped script downloads and cleans up the catalog"
export TEST_CATALOG="${PWD}/ansible/homebrew_vars.yml"
export TMPDIR="${TMP_HOME}"
if catalog_path="$(
  {
    cat main.sh
    cat <<'EOF'
curl() {
  [[ "$1" == "-fsSL" && "$2" == "https://raw.githubusercontent.com/etgonehomie/dev-setup/test-ref/ansible/homebrew_vars.yml" && "$3" == "-o" ]] || return 1
  cp "${TEST_CATALOG}" "$4"
}
ensure_catalog_prereqs
cmp "${TEST_CATALOG}" "${CATALOG_FILE}"
printf '%s\n' "${CATALOG_FILE}"
EOF
  } | (cd "${TMP_HOME}" && DEV_SETUP_REF=test-ref bash -s)
)"; then
  if [[ ! -e "${catalog_path}" ]]; then
    pass "piped script uses the requested ref and removes its catalog"
  else
    fail "piped script did not remove its temporary catalog"
  fi
else
  fail "piped script could not load its catalog"
fi

echo "[13] catalog download failure is reported and cleaned up"
if output="$(
  {
    cat main.sh
    cat <<'EOF'
curl() { printf 'partial' > "$4"; return 1; }
ensure_catalog_prereqs
EOF
  } | (cd "${TMP_HOME}" && bash -s)
)"; then
  fail "failed catalog download should stop the script"
elif [[ "${output}" == *"Error: failed to download package catalog"* ]] && \
     [[ -z "$(find "${TMP_HOME}" -name 'dev-setup-catalog.*' -print)" ]]; then
  pass "failed download reports an error and removes the partial catalog"
else
  fail "failed download was not reported or cleaned up"
fi

echo "[14] standalone script outside repo downloads and cleans up the catalog"
STANDALONE_DIR="${TMP_HOME}/standalone"
mkdir -p "${STANDALONE_DIR}"
cp main.sh "${STANDALONE_DIR}/main.sh"
if standalone_catalog="$(
  (
    cd "${STANDALONE_DIR}"
    DEV_SETUP_SOURCE_ONLY=true DEV_SETUP_REF=standalone-ref bash -c '
      source ./main.sh
      curl() {
        [[ "$1" == "-fsSL" && "$2" == "https://raw.githubusercontent.com/etgonehomie/dev-setup/standalone-ref/ansible/homebrew_vars.yml" && "$3" == "-o" ]] || return 1
        cp "${TEST_CATALOG}" "$4"
      }
      ensure_catalog_prereqs
      cmp "${TEST_CATALOG}" "${CATALOG_FILE}"
      printf "%s\n" "${CATALOG_FILE}"
    '
  )
)"; then
  if [[ ! -e "${standalone_catalog}" ]]; then
    pass "standalone script downloads catalog and cleans up temp file"
  else
    fail "standalone script did not remove its temporary catalog"
  fi
else
  fail "standalone script could not load its catalog"
fi

echo "[15] ansible checkout uses the selected ref"
source main.sh
DEV_SETUP_REF="test-ref"
build_ansible_vars_file() { : > "$1"; }
ansible-pull() { printf '%s\n' "$@" > "${HOME}/ansible-args"; }
run_ansible_pull
if grep -A 1 -x -- '-C' "${HOME}/ansible-args" | grep -qx 'test-ref'; then
  pass "ansible-pull checks out the selected ref"
else
  fail "ansible-pull did not receive the selected ref"
fi
assert_grep "ansible-pull uses full history" '^--full$' "${HOME}/ansible-args"
if grep -A 1 -x -- '-d' "${HOME}/ansible-args" | grep -Fxq -- "${STATE_DIR}/ansible-pull/checkout"; then
  pass "ansible-pull uses a dedicated checkout"
else
  fail "ansible-pull did not receive the dedicated checkout path"
fi

echo "[16] run_wizard selects packages per category and prints verification screen"
wizard_out="$(mktemp)"
wizard_res="$(mktemp)"
if (
  source main.sh
  category_order() { printf 'core\ndev\nsecurity\n'; }
  category_label() {
    case "$1" in
      core) echo "Core CLI" ;;
      dev) echo "Developer Tools" ;;
      security) echo "Security" ;;
    esac
  }
  category_items() {
    case "$1" in
      core) echo "curl git" ;;
      dev) echo "docker postman" ;;
      security) echo "tailscale bitwarden" ;;
    esac
  }
  package_installed() { return 1; }
  package_kind() {
    case "$1" in
      curl|git) echo "formula" ;;
      *) echo "cask" ;;
    esac
  }
  package_desc() { echo "Desc for $1"; }
  save_profile() { :; }
  # core: pick #2 (git); dev: skip (empty); security: pick all; dotfiles: n; proceed: y
  run_wizard >"${wizard_out}" < <(printf '2\n\nall\nn\ny\n')
  printf '%s|%s\n' "$(join_by_comma "${SELECTED_GROUPS[@]:-}")" "$(join_by_comma "${SELECTED_PACKAGE_IDS[@]:-}")" > "${wizard_res}"
); then
  wizard_result="$(cat "${wizard_res}")"
  if [[ "${wizard_result}" == "core,security|git,tailscale,bitwarden" ]]; then
    pass "run_wizard selects per-category items, supports all/skip, and records groups"
  else
    fail "unexpected wizard selection: '${wizard_result}'"
  fi
  assert_grep "verification screen header printed" "Installation Plan Verification" "${wizard_out}"
  assert_grep "verification screen lists git" "- git (formula) — Desc for git" "${wizard_out}"
  assert_grep "verification screen lists tailscale" "- tailscale (cask) — Desc for tailscale" "${wizard_out}"
  assert_grep "verification screen lists totals" "Total packages: 3 (1 formulae, 2 casks)" "${wizard_out}"
  assert_grep "verification screen shows no installed skips" "(none)" "${wizard_out}"
else
  fail "run_wizard failed during per-category selection"
fi
rm -f "${wizard_out}" "${wizard_res}"

echo "[17] verification lists installed prerequisites and filtered packages separately"
wizard_out="${TMP_HOME}/wizard-skips"
if (
  source main.sh
  DRY_RUN=false
  has_command() { [[ "$1" == "brew" ]]; }
  brew() { [[ "$1" == "list" ]]; }
  install_homebrew
  install_ansible
  ensure_wizard_ui_deps
  category_order() { printf 'core\ndev\n'; }
  category_label() { echo "$1"; }
  category_items() {
    case "$1" in
      core) echo "git curl" ;;
      dev) echo "git" ;;
    esac
  }
  package_installed() { [[ "$1" == "git" ]]; }
  package_kind() { echo "formula"; }
  package_desc() { echo "Desc for $1"; }
  save_profile() { :; }
  run_wizard < <(printf 'all\nn\ny\n')
) > "${wizard_out}"; then
  sed -n '/^Skipped because already installed:$/,/^==========================================$/p' "${wizard_out}" > "${TMP_HOME}/skipped-section"
  assert_grep "verification lists installed prerequisite" '  - Homebrew' "${TMP_HOME}/skipped-section"
  assert_grep "verification lists installed UI dependency" '  - gum (formula)' "${TMP_HOME}/skipped-section"
  assert_grep "verification lists filtered package" '  - git (formula)' "${TMP_HOME}/skipped-section"
  assert_not_grep "selected package is not listed as skipped" '  - curl (formula)' "${TMP_HOME}/skipped-section"
  assert_grep "verification retains selected package" '  - curl (formula) — Desc for curl' "${wizard_out}"
  if [[ "$(grep -c -- '  - git (formula)' "${wizard_out}")" -eq 1 ]]; then
    pass "installed package shared by categories appears once"
  else
    fail "installed package shared by categories should appear once"
  fi
else
  fail "wizard with installed packages failed"
fi

echo "[18] verification appears when every package is installed"
wizard_out="${TMP_HOME}/wizard-all-installed"
if (
  source main.sh
  SKIPPED_INSTALLED_ITEMS=()
  category_order() { echo core; }
  category_label() { echo Core; }
  category_items() { echo git; }
  package_installed() { return 0; }
  package_kind() { echo formula; }
  confirm() { return 0; }
  save_profile() { :; }
  run_wizard
  echo "WIZARD_CONTINUED"
) > "${wizard_out}"; then
  assert_grep "all-installed wizard prints verification" "Installation Plan Verification" "${wizard_out}"
  assert_grep "all-installed wizard lists skipped package" '  - git (formula)' "${wizard_out}"
  assert_grep "all-installed wizard reports no selected packages" 'No packages selected' "${wizard_out}"
  assert_grep "empty selection still shows required dependencies" 'Always ensured: oh-my-posh (formula), font-hack-nerd-font (cask)' "${wizard_out}"
  assert_grep "empty selection continues after wizard" 'WIZARD_CONTINUED' "${wizard_out}"
else
  fail "all-installed wizard failed"
fi

echo "[18a] empty saved profile remains a valid selection"
if (
  source main.sh
  printf 'groups: \npackages: \ndotfiles_overwrite_mode: never\n' > "${HOME}/empty-profile.yml"
  load_profile "${HOME}/empty-profile.yml"
  resolve_selection_from_flags
  [[ "${WIZARD_MODE}" == false && ${#SELECTED_PACKAGE_IDS[@]} -eq 0 ]]
); then
  pass "empty profile proceeds without requiring a selection"
else
  fail "empty profile should remain usable"
fi

echo "[18b] empty wizard runs provisioning without querying an empty package"
if (
  source main.sh
  WIZARD_MODE=true
  ensure_state_dirs() { :; }
  preflight_checks() { :; }
  run_prerequisites() { :; }
  ensure_catalog_prereqs() { :; }
  ensure_catalog_parser() { :; }
  should_skip_step() { return 1; }
  write_checkpoint() { :; }
  category_order() { echo core; }
  category_label() { echo Core; }
  category_items() { echo git; }
  package_installed() { [[ -n "$1" ]] || exit 1; return 0; }
  package_kind() { [[ -n "$1" ]] || exit 1; echo formula; }
  confirm() { return 0; }
  save_profile() { :; }
  ensure_rosetta_if_needed() { :; }
  start_sudo_keepalive() { :; }
  run_ansible_pull() {
    build_ansible_vars_file "${HOME}/empty-vars.yml"
    touch "${HOME}/empty-ansible-ran"
  }
  run_setup
  [[ -f "${HOME}/empty-ansible-ran" ]]
  grep -q '^selected_formulae_csv: ""$' "${HOME}/empty-vars.yml"
  grep -q '^selected_casks_csv: ""$' "${HOME}/empty-vars.yml"
  ! grep -q '^  - :' "${REPORT_FILE}"
) > "${TMP_HOME}/wizard-empty-setup"; then
  pass "empty wizard reaches provisioning and produces a clean report"
else
  fail "empty wizard did not reach provisioning cleanly"
fi

echo "[19] newly installed prerequisites are not reported as already installed"
if (
  source main.sh
  SKIPPED_INSTALLED_ITEMS=()
  DRY_RUN=false
  brew() { [[ "$1" == "install" ]]; }
  install_ansible
  ensure_wizard_ui_deps
  [[ ${#SKIPPED_INSTALLED_ITEMS[@]} -eq 0 ]]
); then
  pass "new prerequisites are not recorded as skipped"
else
  fail "new prerequisites should not be recorded as skipped"
fi

echo "[20] wizard backtracking preserves per-category selections"
if (
  source main.sh
  category_order() { printf 'core\ndev\nsecurity\n'; }
  category_label() { echo "$1"; }
  category_items() {
    case "$1" in
      core) echo "git curl" ;;
      dev) echo "git docker" ;;
      security) echo "tailscale" ;;
    esac
  }
  package_installed() { return 1; }
  package_kind() { echo formula; }
  package_desc() { echo "$1"; }
  save_profile() { :; }
  run_wizard < <(printf 'all\nall\nb\nb\n2\n\nnone\nn\ny\n') > /dev/null
  [[ "${SELECTED_GROUPS[*]}" == "core dev" && "${SELECTED_PACKAGE_IDS[*]}" == "curl git docker" ]]
); then
  pass "backtracking updates one category without losing shared or later selections"
else
  fail "backtracking did not preserve per-category selections"
fi

echo "[21] sudo keep-alive handles dry-run, askpass, prompt, and cleanup"
sudo_log="${TMP_HOME}/sudo-calls.log"
if (
  source main.sh
  has_command() { [[ "$1" == "sudo" ]]; }
  sudo() {
    printf '%s\n' "$*" >> "${sudo_log}"
    if [[ "$1" == "-n" ]]; then
      return 1
    fi
    return 0
  }

  DRY_RUN=true
  start_sudo_keepalive
  [[ ! -s "${sudo_log}" && -z "${SUDO_KEEPALIVE_PID}" ]] || exit 1

  DRY_RUN=false
  SUDO_ASKPASS=""
  start_sudo_keepalive >/dev/null
  [[ -n "${SUDO_KEEPALIVE_PID}" ]] && kill -0 "${SUDO_KEEPALIVE_PID}" 2>/dev/null || exit 1
  stop_sudo_keepalive
  [[ -z "${SUDO_KEEPALIVE_PID}" ]] || exit 1

  SUDO_ASKPASS="/usr/local/bin/mock-askpass"
  start_sudo_keepalive >/dev/null
  stop_sudo_keepalive
); then
  assert_grep "prompts sudo -v when uncached" '^-v$' "${sudo_log}"
  assert_grep "uses sudo -A -v when SUDO_ASKPASS is set" '^-A -v$' "${sudo_log}"
  pass "sudo keep-alive starts, skips dry-run, and stops cleanly"
else
  fail "sudo keep-alive test failed"
fi

echo "[22] resume refreshes sudo keep-alive before running ansible-pull"
if (
  source main.sh
  CALL_ORDER=()
  parse_args() { RESUME=true; }
  ensure_state_dirs() { :; }
  should_skip_step() { [[ "$1" != "ansible" ]]; }
  ensure_catalog_prereqs() { :; }
  ensure_catalog_parser() { :; }
  resolve_selection_from_flags() { SELECTED_GROUPS=(); SELECTED_PACKAGE_IDS=("windows-app"); }
  ensure_rosetta_if_needed() { :; }
  record_preinstalled() { :; }
  start_sudo_keepalive() { CALL_ORDER+=("sudo"); }
  run_ansible_pull() { CALL_ORDER+=("ansible"); }
  write_checkpoint() { :; }
  write_report() { :; }
  main >/dev/null
  [[ "${CALL_ORDER[*]}" == "sudo ansible" ]]
); then
  pass "resume refreshes sudo before ansible-pull"
else
  fail "resume did not refresh sudo before ansible-pull"
fi

print_results_and_exit
