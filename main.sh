#!/bin/bash
set -euo pipefail

GIT_REPO="https://github.com/etgonehomie/dev-setup.git"
DEV_SETUP_REF="${DEV_SETUP_REF:-main}"
PLAYBOOK_FILENAME="main.yml"
STATE_DIR="${HOME}/.local/state/dev-setup"
STATE_FILE="${STATE_DIR}/checkpoint.env"
REPORT_FILE="${STATE_DIR}/last-report.txt"
PROFILE_PATH="${HOME}/.config/dev-setup/profile.yml"
SCRIPT_FROM_STDIN=false
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  CATALOG_FILE="${SCRIPT_DIR}/ansible/homebrew_vars.yml"
else
  SCRIPT_FROM_STDIN=true
  CATALOG_FILE=""
fi

WIZARD_MODE=false
AUTO_CONFIRM=false
DRY_RUN=false
DO_UPGRADE=false
DO_CLEANUP=false
RESUME=false
APPLY_RAYCAST_CONFIG=false
DOTFILES_OVERWRITE_MODE="prompt"
GROUPS_CSV=""
PACKAGES_CSV=""
PROFILE_EXPLICIT=false

declare -a SELECTED_GROUPS=()
declare -a SELECTED_PACKAGE_IDS=()
declare -a PREINSTALLED_IDS=()

log() {
  echo "[$(date +'%Y-%m-%d %H:%M:%S')] $*"
}

usage() {
  cat <<'EOF'
Usage: main.sh [options]

Options:
  --wizard                 Run interactive category/package wizard
  --yes                    Non-interactive mode; auto-confirm prompts
  --profile <path>         Load selections from profile YAML
  --groups <csv>           Category list (e.g., core,dev,productivity)
  --packages <csv>         Package IDs override (e.g., git,raycast,ollama)
  --raycast-config         Apply Raycast config import step
  --upgrade                Run brew upgrade before provisioning
  --cleanup                Cleanup ansible-pull cache after success
  --dry-run                Preview actions without mutating system
  --resume                 Resume from checkpoint file
  --help                   Show this help
EOF
}

category_label() {
  local category="$1"
  yq -r ".package_catalog.\"${category}\".label // \"${category}\"" "${CATALOG_FILE}"
}

category_items() {
  local category="$1"
  yq -r ".package_catalog.\"${category}\".packages[].id" "${CATALOG_FILE}" 2>/dev/null | tr '\n' ' '
}

package_kind() {
  local package_id="$1"
  yq -r ".package_catalog[]?.packages[]? | select(.id == \"${package_id}\") | .type" "${CATALOG_FILE}" | head -1
}

package_desc() {
  local package_id="$1"
  yq -r ".package_catalog[]?.packages[]? | select(.id == \"${package_id}\") | .desc" "${CATALOG_FILE}" | head -1
}

category_order() {
  yq -r '.category_order[]' "${CATALOG_FILE}"
}

TEMP_CATALOG_FILE=""

cleanup_temp_catalog() {
  if [[ -n "${TEMP_CATALOG_FILE}" ]]; then
    rm -f -- "${TEMP_CATALOG_FILE}"
  fi
}

ensure_catalog_prereqs() {
  if [[ -z "${CATALOG_FILE}" || ! -f "${CATALOG_FILE}" ]]; then
    TEMP_CATALOG_FILE="$(mktemp "${TMPDIR:-/tmp}/dev-setup-catalog.XXXXXX")"
    CATALOG_FILE="${TEMP_CATALOG_FILE}"
    trap cleanup_temp_catalog EXIT
    if ! curl -fsSL "https://raw.githubusercontent.com/etgonehomie/dev-setup/${DEV_SETUP_REF}/ansible/homebrew_vars.yml" -o "${CATALOG_FILE}"; then
      log "Error: failed to download package catalog for ref ${DEV_SETUP_REF}."
      exit 1
    fi
  fi
  if [[ ! -f "${CATALOG_FILE}" ]]; then
    log "Error: package catalog not found at ${CATALOG_FILE}"
    exit 1
  fi
}

ensure_catalog_parser() {
  if ! has_command yq; then
    log "Error: yq is required to parse ${CATALOG_FILE}."
    exit 1
  fi
}

has_command() {
  command -v "$1" >/dev/null 2>&1
}

ensure_state_dirs() {
  mkdir -p "${STATE_DIR}" "$(dirname "${PROFILE_PATH}")"
}

write_checkpoint() {
  local step="$1"
  mkdir -p "${STATE_DIR}"
  if [[ -f "${STATE_FILE}" ]] && grep -q "^${step}=done$" "${STATE_FILE}"; then
    return 0
  fi
  echo "${step}=done" >> "${STATE_FILE}"
}

step_done() {
  local step="$1"
  [[ -f "${STATE_FILE}" ]] && grep -q "^${step}=done$" "${STATE_FILE}"
}

should_skip_step() {
  local step="$1"
  [[ "${RESUME}" == "true" ]] && step_done "${step}"
}

append_unique() {
  local value="$1"
  shift
  local item
  for item in "$@"; do
    if [[ "${item}" == "${value}" ]]; then
      return 1
    fi
  done
  return 0
}

array_contains() {
  local target="$1"
  shift
  local item
  for item in "$@"; do
    [[ "${item}" == "${target}" ]] && return 0
  done
  return 1
}

parse_csv_into_array() {
  local csv="$1"
  local out_name="$2"
  local raw token
  eval "${out_name}=()"
  [[ -z "${csv}" ]] && return 0
  IFS=',' read -r -a raw <<< "${csv}"
  for token in "${raw[@]}"; do
    token="$(echo "${token}" | xargs)"
    [[ -z "${token}" ]] && continue
    eval "${out_name}+=(\"\${token}\")"
  done
}

join_by_comma() {
  local IFS=','
  echo "$*"
}

confirm() {
  local prompt="$1"
  if [[ "${AUTO_CONFIRM}" == "true" ]]; then
    return 0
  fi
  if has_command gum && [[ -t 0 ]]; then
    gum confirm "${prompt}"
    return $?
  fi
  read -r -p "${prompt} [y/N] " choice
  [[ "${choice}" =~ ^[Yy]$ ]]
}

package_installed() {
  local package_id="$1"
  local kind
  kind="$(package_kind "${package_id}")"
  if ! has_command brew; then
    return 1
  fi
  if [[ "${kind}" == "formula" ]]; then
    brew list --formula "${package_id}" >/dev/null 2>&1
  else
    brew list --cask "${package_id}" >/dev/null 2>&1
  fi
}

record_preinstalled() {
  PREINSTALLED_IDS=()
  local package_id
  for package_id in "${SELECTED_PACKAGE_IDS[@]:-}"; do
    if package_installed "${package_id}"; then
      PREINSTALLED_IDS+=("${package_id}")
    fi
  done
}

is_preinstalled() {
  local package_id="$1"
  array_contains "${package_id}" "${PREINSTALLED_IDS[@]:-}"
}

is_mac() { [[ "$(uname -s)" == "Darwin" ]]; }
is_apple_silicon() { [[ "$(uname -m)" == "arm64" ]]; }

preflight_checks() {
  is_mac || { log "Error: macOS only."; exit 1; }
  has_command curl || { log "Error: curl is required."; exit 1; }
  curl -fsSI https://github.com >/dev/null || { log "Error: github.com unreachable."; exit 1; }
  curl -fsSI https://raw.githubusercontent.com >/dev/null || { log "Error: raw.githubusercontent.com unreachable."; exit 1; }

  if has_command sudo && ! sudo -n true >/dev/null 2>&1; then
    log "Sudo permission required. Prompting once..."
    sudo -v
  fi
}

detect_rosetta_requirement() {
  array_contains "4k-video-downloader-plus" "${SELECTED_PACKAGE_IDS[@]:-}"
}

ensure_rosetta_if_needed() {
  if ! is_apple_silicon || ! detect_rosetta_requirement; then
    return 0
  fi
  if /usr/sbin/pkgutil --pkg-info com.apple.pkg.RosettaUpdateAuto >/dev/null 2>&1; then
    log "Rosetta already installed."
    return 0
  fi
  if [[ "${DRY_RUN}" == "true" ]]; then
    log "Dry-run: would install Rosetta."
    return 0
  fi
  if confirm "Install Rosetta now?"; then
    /usr/sbin/softwareupdate --install-rosetta --agree-to-license
  fi
}

get_brew_prefix() {
  if is_apple_silicon; then echo "/opt/homebrew"; else echo "/usr/local"; fi
}

install_homebrew() {
  if has_command brew; then
    log "Homebrew already installed."
    return 0
  fi
  [[ "${DRY_RUN}" == "true" ]] && { log "Dry-run: would install Homebrew."; return 0; }
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
}

update_homebrew_paths() {
  if [[ "${DRY_RUN}" == "true" ]]; then
    log "Dry-run: skipping Homebrew shell profile updates."
    return 0
  fi
  local brew_prefix brew_path zprofile
  brew_prefix="$(get_brew_prefix)"
  brew_path="${brew_prefix}/bin/brew"
  zprofile="${HOME}/.zprofile"
  [[ -f "${zprofile}" ]] || touch "${zprofile}"
  if ! grep -q "eval \"\$(${brew_path} shellenv)\"" "${zprofile}" 2>/dev/null; then
    echo "eval \"\$(${brew_path} shellenv)\"" >> "${zprofile}"
  fi
  if has_command brew; then
    return 0
  fi
  if [[ -x "${brew_path}" ]]; then
    eval "$("${brew_path}" shellenv)"
  fi
}

update_homebrew() { [[ "${DRY_RUN}" == "true" ]] || brew update; }
upgrade_homebrew() { [[ "${DO_UPGRADE}" == "true" && "${DRY_RUN}" != "true" ]] && brew upgrade || true; }

install_ansible() {
  if brew list ansible >/dev/null 2>&1; then
    return 0
  fi
  [[ "${DRY_RUN}" == "true" ]] && { log "Dry-run: would install ansible."; return 0; }
  brew install ansible
}

ensure_wizard_ui_deps() {
  [[ "${DRY_RUN}" == "true" ]] && { log "Dry-run: would install gum/fzf."; return 0; }
  if ! brew list gum >/dev/null 2>&1; then
    brew install gum || log "Warning: gum install failed; using plain prompts."
  fi
  if ! brew list fzf >/dev/null 2>&1; then
    brew install fzf || log "Warning: fzf install failed; using plain prompts."
  fi
  if ! brew list yq >/dev/null 2>&1; then
    brew install yq || { log "Error: yq install failed."; exit 1; }
  fi
}

select_packages_for_group() {
  local group="$1"
  local step_index="${2:-}"
  local step_total="${3:-}"
  local label items item
  local missing_items=()
  local picked_items=()
  label="$(category_label "${group}")"
  items="$(category_items "${group}")"
  for item in ${items}; do
    if ! package_installed "${item}"; then
      missing_items+=("${item}")
    fi
  done
  if [[ ${#missing_items[@]} -eq 0 ]]; then
    log "All ${label} (${group}) items already installed."
    return 0
  fi

  local header="${label} (${group})"
  if [[ -n "${step_index}" && -n "${step_total}" ]]; then
    header="[${step_index}/${step_total}] ${header}"
  fi

  if has_command gum && [[ -t 0 ]]; then
    local options=()
    local desc chosen_output chosen_id
    local delim=$'\t'
    for item in "${missing_items[@]}"; do
      desc="$(package_desc "${item}")"
      options+=("${item} — ${desc}${delim}${item}")
    done
    local height="${#options[@]}"
    [[ "${height}" -lt 5 ]] && height=5
    if ! chosen_output="$(gum choose --no-limit --ordered --show-help \
      --height="${height}" \
      --header="${header} — space/x: toggle, ctrl+a: select/deselect all, enter: next" \
      --label-delimiter="${delim}" \
      "${options[@]}")"; then
      log "Wizard cancelled."
      exit 1
    fi
    while IFS= read -r chosen_id; do
      [[ -z "${chosen_id}" ]] && continue
      picked_items+=("${chosen_id}")
    done <<< "${chosen_output}"
  else
    echo ""
    echo "${header}"
    local i=1
    for item in "${missing_items[@]}"; do
      echo "  ${i}) ${item} — $(package_desc "${item}")"
      i=$((i + 1))
    done
    local selection token idx
    read -r -p "Select numbers (e.g. 1 3), 'all', or Enter to skip (q to quit): " selection || {
      log "Wizard cancelled."
      exit 1
    }
    selection="$(echo "${selection}" | xargs)"
    case "${selection}" in
      ""|none|0) ;;
      q|Q|quit|QUIT)
        log "Wizard cancelled."
        exit 1
        ;;
      all|ALL|a|A|'*')
        picked_items=("${missing_items[@]}")
        ;;
      *)
        selection="${selection//,/ }"
        for token in ${selection}; do
          if [[ "${token}" =~ ^[0-9]+$ ]] && (( token >= 1 && token <= ${#missing_items[@]} )); then
            idx=$((token - 1))
            picked_items+=("${missing_items[${idx}]}")
          fi
        done
        ;;
    esac
  fi

  if [[ ${#picked_items[@]} -gt 0 ]]; then
    if append_unique "${group}" "${SELECTED_GROUPS[@]:-}"; then
      SELECTED_GROUPS+=("${group}")
    fi
    for item in "${picked_items[@]}"; do
      if append_unique "${item}" "${SELECTED_PACKAGE_IDS[@]:-}"; then
        SELECTED_PACKAGE_IDS+=("${item}")
      fi
    done
  fi
}

render_verification_summary() {
  local group item items kind desc
  local formula_count=0
  local cask_count=0

  echo ""
  echo "=========================================="
  echo "  Installation Plan Verification"
  echo "=========================================="
  for group in "${SELECTED_GROUPS[@]:-}"; do
    [[ -z "${group}" ]] && continue
    echo ""
    echo "$(category_label "${group}") (${group}):"
    items="$(category_items "${group}")"
    for item in ${items}; do
      if array_contains "${item}" "${SELECTED_PACKAGE_IDS[@]:-}"; then
        kind="$(package_kind "${item}")"
        desc="$(package_desc "${item}")"
        echo "  - ${item} (${kind}) — ${desc}"
        if [[ "${kind}" == "formula" ]]; then
          formula_count=$((formula_count + 1))
        else
          cask_count=$((cask_count + 1))
        fi
      fi
    done
  done
  echo ""
  echo "Total packages: ${#SELECTED_PACKAGE_IDS[@]} (${formula_count} formulae, ${cask_count} casks)"
  echo "Raycast config import: ${APPLY_RAYCAST_CONFIG}"
  echo "Dotfiles overwrite mode: ${DOTFILES_OVERWRITE_MODE}"
  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "Dry run: true"
  fi
  echo "=========================================="
  echo ""
}

run_wizard() {
  SELECTED_GROUPS=()
  SELECTED_PACKAGE_IDS=()
  local all_groups=()
  local group
  while IFS= read -r group; do
    [[ -z "${group}" ]] && continue
    all_groups+=("${group}")
  done < <(category_order)

  local total="${#all_groups[@]}"
  local idx=0
  for group in "${all_groups[@]:-}"; do
    [[ -z "${group}" ]] && continue
    idx=$((idx + 1))
    select_packages_for_group "${group}" "${idx}" "${total}"
  done
  [[ ${#SELECTED_PACKAGE_IDS[@]} -eq 0 ]] && { log "No packages selected."; exit 0; }

  if array_contains "raycast" "${SELECTED_PACKAGE_IDS[@]:-}"; then
    if confirm "Apply Raycast settings import too?"; then
      APPLY_RAYCAST_CONFIG=true
    fi
  fi

  if confirm "Allow replacing existing dotfiles with timestamped backups?"; then
    DOTFILES_OVERWRITE_MODE="always"
  else
    DOTFILES_OVERWRITE_MODE="never"
  fi

  render_verification_summary
  confirm "Proceed with this plan?" || exit 1
  save_profile "${PROFILE_PATH}"
}

save_profile() {
  local profile_path="$1"
  mkdir -p "$(dirname "${profile_path}")"
  cat > "${profile_path}" <<EOF
groups: $(join_by_comma "${SELECTED_GROUPS[@]:-}")
packages: $(join_by_comma "${SELECTED_PACKAGE_IDS[@]:-}")
apply_raycast_config: ${APPLY_RAYCAST_CONFIG}
dotfiles_overwrite_mode: ${DOTFILES_OVERWRITE_MODE}
EOF
}

load_profile() {
  local profile_path="$1"
  [[ -f "${profile_path}" ]] || { log "Error: profile not found at ${profile_path}"; exit 1; }
  GROUPS_CSV="$(grep -E '^groups:' "${profile_path}" | head -1 | cut -d':' -f2- | xargs || true)"
  PACKAGES_CSV="$(grep -E '^packages:' "${profile_path}" | head -1 | cut -d':' -f2- | xargs || true)"
  local raycast_val dotfile_mode
  raycast_val="$(grep -E '^apply_raycast_config:' "${profile_path}" | head -1 | cut -d':' -f2- | xargs || true)"
  dotfile_mode="$(grep -E '^dotfiles_overwrite_mode:' "${profile_path}" | head -1 | cut -d':' -f2- | xargs || true)"
  [[ "${raycast_val}" == "true" ]] && APPLY_RAYCAST_CONFIG=true
  [[ -n "${dotfile_mode}" ]] && DOTFILES_OVERWRITE_MODE="${dotfile_mode}"
}

resolve_selection_from_flags() {
  if [[ -z "${SELECTED_GROUPS+_}" ]]; then SELECTED_GROUPS=(); fi
  if [[ -z "${SELECTED_PACKAGE_IDS+_}" ]]; then SELECTED_PACKAGE_IDS=(); fi
  if [[ -n "${GROUPS_CSV}" ]]; then
    parse_csv_into_array "${GROUPS_CSV}" SELECTED_GROUPS
  fi
  if [[ -n "${PACKAGES_CSV}" ]]; then
    parse_csv_into_array "${PACKAGES_CSV}" SELECTED_PACKAGE_IDS
  fi

  if [[ ${#SELECTED_GROUPS[@]} -gt 0 && ${#SELECTED_PACKAGE_IDS[@]} -eq 0 ]]; then
    local group item items
    for group in "${SELECTED_GROUPS[@]:-}"; do
      items="$(category_items "${group}")"
      for item in ${items}; do
        if append_unique "${item}" "${SELECTED_PACKAGE_IDS[@]:-}"; then
          SELECTED_PACKAGE_IDS+=("${item}")
        fi
      done
    done
  fi

  if [[ ${#SELECTED_GROUPS[@]} -eq 0 && ${#SELECTED_PACKAGE_IDS[@]} -eq 0 ]]; then
    if [[ -t 0 && "${AUTO_CONFIRM}" != "true" ]]; then
      WIZARD_MODE=true
    else
      log "No selections provided. Use --wizard, --profile, --groups, or --packages."
      exit 1
    fi
  fi
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --wizard) WIZARD_MODE=true; shift ;;
      --yes) AUTO_CONFIRM=true; shift ;;
      --profile) PROFILE_PATH="$2"; PROFILE_EXPLICIT=true; shift 2 ;;
      --groups) GROUPS_CSV="$2"; shift 2 ;;
      --packages) PACKAGES_CSV="$2"; shift 2 ;;
      --raycast-config) APPLY_RAYCAST_CONFIG=true; shift ;;
      --import-mac-settings|--mac-settings-file)
        log "Error: mac settings import moved to mac-settings/import.sh."
        log "Run: bash mac-settings/import.sh [--source <path>] [--dry-run]"
        exit 1
        ;;
      --upgrade) DO_UPGRADE=true; shift ;;
      --cleanup) DO_CLEANUP=true; shift ;;
      --dry-run) DRY_RUN=true; shift ;;
      --resume) RESUME=true; shift ;;
      --help|-h) usage; exit 0 ;;
      *) log "Unknown option: $1"; usage; exit 1 ;;
    esac
  done
}

build_ansible_vars_file() {
  local file_path="$1"
  local formulae=()
  local casks=()
  local package_id kind
  for package_id in "${SELECTED_PACKAGE_IDS[@]:-}"; do
    kind="$(package_kind "${package_id}")"
    [[ -z "${kind}" ]] && continue
    if [[ "${kind}" == "formula" ]]; then
      formulae+=("${package_id}")
    else
      casks+=("${package_id}")
    fi
  done
  cat > "${file_path}" <<EOF
selected_groups_csv: "$(join_by_comma "${SELECTED_GROUPS[@]:-}")"
selected_formulae_csv: "$(join_by_comma "${formulae[@]:-}")"
selected_casks_csv: "$(join_by_comma "${casks[@]:-}")"
apply_raycast_config: ${APPLY_RAYCAST_CONFIG}
dotfiles_overwrite_mode: "${DOTFILES_OVERWRITE_MODE}"
cleanup_cache: ${DO_CLEANUP}
dry_run_mode: ${DRY_RUN}
EOF
}

run_ansible_pull() {
  local extra_vars_file cmd=()
  extra_vars_file="$(mktemp)"
  build_ansible_vars_file "${extra_vars_file}"
  cmd=(ansible-pull -U "${GIT_REPO}" -C "${DEV_SETUP_REF}" "${PLAYBOOK_FILENAME}" -e "@${extra_vars_file}")
  [[ "${DRY_RUN}" == "true" ]] && cmd+=(--check)
  "${cmd[@]}"
  rm -f "${extra_vars_file}"
}

write_report() {
  mkdir -p "${STATE_DIR}"
  : > "${REPORT_FILE}"
  {
    echo "Dev Setup Report ($(date '+%Y-%m-%d %H:%M:%S'))"
    echo "Groups: $(join_by_comma "${SELECTED_GROUPS[@]:-}")"
    echo "Packages: $(join_by_comma "${SELECTED_PACKAGE_IDS[@]:-}")"
    echo
    echo "Results:"
  } >> "${REPORT_FILE}"

  local package_id
  for package_id in "${SELECTED_PACKAGE_IDS[@]:-}"; do
    if is_preinstalled "${package_id}"; then
      echo "  - ${package_id}: already_present" >> "${REPORT_FILE}"
    elif package_installed "${package_id}"; then
      echo "  - ${package_id}: installed" >> "${REPORT_FILE}"
    else
      echo "  - ${package_id}: failed" >> "${REPORT_FILE}"
    fi
  done

  if [[ "${APPLY_RAYCAST_CONFIG}" == "true" && -z "${RAYCAST_PASSWORD:-}" ]]; then
    echo "  - raycast-config: manual_action_required (set RAYCAST_PASSWORD and rerun with --raycast-config)" >> "${REPORT_FILE}"
  fi
  log "Report written to ${REPORT_FILE}"
}

run_prerequisites() {
  install_homebrew
  update_homebrew_paths
  if has_command brew; then
    update_homebrew
    upgrade_homebrew
    install_ansible
    ensure_wizard_ui_deps
  fi
}

run_setup() {
  ensure_state_dirs

  if should_skip_step "preflight"; then log "Resume: skipping preflight."; else preflight_checks; write_checkpoint "preflight"; fi

  if should_skip_step "prereqs"; then log "Resume: skipping prereqs."; else run_prerequisites; write_checkpoint "prereqs"; fi
  ensure_catalog_prereqs

  if [[ -f "${PROFILE_PATH}" && "${WIZARD_MODE}" != "true" && -z "${GROUPS_CSV}" && -z "${PACKAGES_CSV}" ]]; then
    load_profile "${PROFILE_PATH}"
  fi

  ensure_catalog_parser
  resolve_selection_from_flags
  if should_skip_step "selection"; then
    log "Resume: using prior selection state."
  else
    [[ "${WIZARD_MODE}" == "true" ]] && run_wizard
    write_checkpoint "selection"
  fi

  ensure_rosetta_if_needed
  record_preinstalled

  if should_skip_step "ansible"; then log "Resume: skipping ansible."; else run_ansible_pull; write_checkpoint "ansible"; fi
  write_report
  log "Setup complete."
}

main() {
  parse_args "$@"
  if [[ "${SCRIPT_FROM_STDIN}" == "true" && "${WIZARD_MODE}" == "true" && "${AUTO_CONFIRM}" != "true" ]]; then
    if ! (: </dev/tty) 2>/dev/null; then
      log "Error: the interactive wizard requires a controlling terminal."
      exit 1
    fi
    run_setup </dev/tty
  else
    run_setup
  fi
}

if [[ "${DEV_SETUP_SOURCE_ONLY:-false}" != "true" ]]; then
  main "$@"
fi
