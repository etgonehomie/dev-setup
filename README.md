# dev-setup

Flexible macOS workstation bootstrap with an interactive wizard front-end and Ansible backend.

## Requirements
- macOS
- `curl`
- internet access to `github.com` and `raw.githubusercontent.com`

If `curl` is not installed:

```bash
# Install Homebrew (if needed)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Install curl
brew install curl
```

## Quick Start (no clone)

### Interactive wizard
```bash
curl -fsSL https://raw.githubusercontent.com/etgonehomie/dev-setup/main/main.sh | bash -s -- --wizard
```

The piped wizard reads prompts from your terminal and downloads its package catalog.
Its verification screen lists packages and prerequisites skipped because they are
already installed separately from the installation plan.

In the interactive selector, use Up/Down to move, Enter, Space, or `x` to
toggle a package, `a` or Ctrl+A to toggle all, and Left/Right to move between
categories. The current item is yellow; packages selected for installation are
green. Cmd+A is handled by the terminal rather than sent to the wizard; use
`a` or Ctrl+A, or configure the terminal to send Ctrl+A for Cmd+A.
Without `fzf`, the text prompts accept `b` to go back.

Oh My Posh is optional: select it under **Core CLI** to use the configured
prompt in WezTerm. On subsequent setup runs, an installed but unlinked Oh My
Posh is linked even if it is not selected. A conflicting themes directory is
backed up under `~/.config/dev-setup/backups` before linking. If WezTerm reports
that it cannot find `oh-my-posh`, run:

```bash
brew install oh-my-posh
# If it is already installed but not linked:
brew link oh-my-posh
exec zsh
```

If Homebrew reports a linking conflict, follow its instructions rather than
overwriting conflicting files blindly. Existing dotfiles are preserved unless
you chose to overwrite them, so update your existing `~/.zshrc` separately if
it still calls `oh-my-posh` without checking whether it exists.
Setup also ensures Hack Nerd Font is installed when WezTerm is selected, already
installed as a Homebrew cask, or present in a standard Applications folder.

### Reuse saved profile (non-interactive)
```bash
curl -fsSL https://raw.githubusercontent.com/etgonehomie/dev-setup/main/main.sh | bash -s -- --profile ~/.config/dev-setup/profile.yml --yes
```

### Dry run
```bash
curl -fsSL https://raw.githubusercontent.com/etgonehomie/dev-setup/main/main.sh | bash -s -- --wizard --dry-run
```

## Safety / reproducibility options

### Pin to a tag
```bash
curl -fsSL https://raw.githubusercontent.com/etgonehomie/dev-setup/v1.0.0/main.sh | DEV_SETUP_REF=v1.0.0 bash -s -- --wizard
```

### Pin to a commit SHA
```bash
curl -fsSL https://raw.githubusercontent.com/etgonehomie/dev-setup/<commit-sha>/main.sh | DEV_SETUP_REF=<commit-sha> bash -s -- --wizard
```

Set `DEV_SETUP_REF` to the same tag or commit used in the script URL so the catalog and Ansible checkout use that ref too. It defaults to `main`.

The setup uses a full-history checkout at `~/.local/state/dev-setup/ansible-pull/checkout`.
This avoids false local-commit conflicts caused by Ansible's default shallow clone.
Any older checkout under `~/.ansible/pull/` is left untouched.

## Script reference

### `main.sh` (full setup)
Run locally:
```bash
bash main.sh [flags]
```

Key flags:
- `--wizard`: category-first interactive flow
- `--profile <path>`: load saved profile file
- `--yes`: non-interactive mode
- `--groups <csv>`: select categories directly
- `--packages <csv>`: select specific package IDs
- `--upgrade`: run `brew upgrade` before provisioning
- `--resume`: resume using checkpoint state
- `--cleanup`: remove ansible-pull clone cache at end
- `--dry-run`: preview only
- `--help`: show all options

Examples:
```bash
# Interactive wizard
bash main.sh --wizard

# Non-interactive from profile
bash main.sh --profile ~/.config/dev-setup/profile.yml --yes
```

### `mac-settings/export-once.sh` (source Mac)
Export one-time macOS settings from your current Mac:
```bash
bash mac-settings/export-once.sh
```

Flags:
- `--output-dir <path>`: export destination (default `~/.config/dev-setup/mac-settings-export`)
- `--force`: overwrite an existing export directory
- `--help`: show all options

Examples:
```bash
# Standard one-time export
bash mac-settings/export-once.sh

# Re-export and overwrite prior output
bash mac-settings/export-once.sh --force
```

### `mac-settings/import.sh` (target Mac)
Apply exported settings directly. This is the only supported import path:
```bash
bash mac-settings/import.sh
```

Flags:
- `--source <path>`: path to exported settings script (default `~/.config/dev-setup/mac-settings-export/exported-settings.sh`)
- `--dry-run`: print what would run without applying settings
- `--help`: show all options

Examples:
```bash
# Import from default location
bash mac-settings/import.sh

# Import from custom location
bash mac-settings/import.sh --source ~/Downloads/exported-settings.sh
```
