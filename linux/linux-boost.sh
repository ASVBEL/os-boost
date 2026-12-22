#!/usr/bin/env bash
# linux-boost — MakuTweaker-style interactive system tweaker, cleaner & dev setup
# Supports Ubuntu, Debian, Linux Mint (apt) and Arch Linux (pacman).
set -uo pipefail

VERSION="1.0.0"

# Configurable paths (overridable in sandbox tests)
STATE_DIR="${LINUX_BOOST_STATE_DIR:-$HOME/.linux-boost}"
BASELINE_DIR="$STATE_DIR/baseline"
SYSCTL_DIR="${LINUX_BOOST_SYSCTL_DIR:-/etc/sysctl.d}"
SYSCTL_FILE="$SYSCTL_DIR/99-linux-boost.conf"
OS_RELEASE_FILE="${LINUX_BOOST_OS_RELEASE:-/etc/os-release}"

MARKER_START="# >>> linux-boost >>>"
MARKER_END="# <<< linux-boost <<<"

# Runtime flags
DRY_RUN=0
AUTO_YES=0
ACTION="menu"
PRESET=""
ITEMS_ARG=""
DISTRO_OVERRIDE=""

# Detected distro state
DISTRO="unknown"
PKG_FAMILY="unknown"

# Counters
SUCCEEDED=0
SKIPPED=0
FAILED=0

# Colors (disabled when not a tty)
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'
  C_RED=$'\033[31m'
  C_CYAN=$'\033[36m'
else
  C_RESET=""; C_BOLD=""; C_DIM=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_CYAN=""
fi

log_info() { printf "%s[INFO]%s %s\n" "$C_CYAN" "$C_RESET" "$*"; }
log_ok()   { printf "%s[OK]%s   %s\n" "$C_GREEN" "$C_RESET" "$*"; }
log_skip() { printf "%s[SKIP]%s %s\n" "$C_YELLOW" "$C_RESET" "$*"; }
log_err()  { printf "%s[FAIL]%s %s\n" "$C_RED" "$C_RESET" "$*" >&2; }

# ---------------------------------------------------------------------------
# Item registry (ordered)
# ---------------------------------------------------------------------------
ITEM_IDS=(
  clean_pkg_cache
  clean_orphans
  clean_journal
  clean_thumbnails
  clean_trash
  pkg_core_net
  pkg_build
  pkg_search
  pkg_monitor
  pkg_python
  pkg_node
  opt_swappiness
  opt_inotify
  opt_fstrim
  ux_shell_rc
  ux_git_defaults
  ux_desktop_ui
)

declare -A ITEM_CAT=(
  [clean_pkg_cache]="1"
  [clean_orphans]="1"
  [clean_journal]="1"
  [clean_thumbnails]="1"
  [clean_trash]="1"
  [pkg_core_net]="2"
  [pkg_build]="2"
  [pkg_search]="2"
  [pkg_monitor]="2"
  [pkg_python]="2"
  [pkg_node]="2"
  [opt_swappiness]="3"
  [opt_inotify]="3"
  [opt_fstrim]="3"
  [ux_shell_rc]="4"
  [ux_git_defaults]="4"
  [ux_desktop_ui]="4"
)

declare -A ITEM_LABEL=(
  [clean_pkg_cache]="Package manager cache cleanup (apt clean+autoremove / pacman -Sc)"
  [clean_orphans]="Orphan packages cleanup (optional, off by default)"
  [clean_journal]="Systemd journal vacuum (keep last 7 days)"
  [clean_thumbnails]="Thumbnail cache cleanup (~/.cache/thumbnails)"
  [clean_trash]="Empty user Trash (~/.local/share/Trash, optional, off by default)"
  [pkg_core_net]="Core CLI tools (git, curl, wget, unzip, jq)"
  [pkg_build]="Build toolchain (build-essential / base-devel)"
  [pkg_search]="Modern search tools (ripgrep, fd-find/fd, fzf)"
  [pkg_monitor]="Terminal & monitoring (htop, tmux)"
  [pkg_python]="Python 3 toolchain (python3, pip, venv)"
  [pkg_node]="Node.js & npm"
  [opt_swappiness]="Set vm.swappiness=10 via /etc/sysctl.d/99-linux-boost.conf"
  [opt_inotify]="Set fs.inotify.max_user_watches=524288 via 99-linux-boost.conf"
  [opt_fstrim]="Enable SSD periodic TRIM (fstrim.timer)"
  [ux_shell_rc]="Shell aliases & history improvements (~/.bashrc, ~/.zshrc)"
  [ux_git_defaults]="Sensible git defaults (main branch, color.ui, autocrlf)"
  [ux_desktop_ui]="GNOME / Cinnamon UI tweaks via gsettings (if installed)"
)

declare -A SELECTED=()
for id in "${ITEM_IDS[@]}"; do
  SELECTED[$id]=0
done

CAT_NAMES=(
  ""
  "Junk & Cache Cleanup"
  "Libraries & Dev Tools"
  "System Optimization"
  "Shell & Desktop UX"
)

# ---------------------------------------------------------------------------
# Distro detection
# ---------------------------------------------------------------------------
normalize_distro() {
  local raw="${1,,}"
  case "$raw" in
    ubuntu) echo "ubuntu" ;;
    debian) echo "debian" ;;
    mint|linuxmint) echo "mint" ;;
    arch|archlinux) echo "arch" ;;
    *) echo "unknown" ;;
  esac
}

detect_distro() {
  if [[ -n "$DISTRO_OVERRIDE" ]]; then
    DISTRO="$(normalize_distro "$DISTRO_OVERRIDE")"
    if [[ "$DISTRO" == "unknown" ]]; then
      log_err "Unsupported --distro value: '$DISTRO_OVERRIDE' (expected: ubuntu, debian, mint, arch)"
      exit 2
    fi
  elif [[ -r "$OS_RELEASE_FILE" ]]; then
    local id="" id_like=""
    while IFS='=' read -r k v; do
      v="${v%\"}"
      v="${v#\"}"
      v="${v%\'}"
      v="${v#\'}"
      case "$k" in
        ID) id="${v,,}" ;;
        ID_LIKE) id_like="${v,,}" ;;
      esac
    done < "$OS_RELEASE_FILE"

    DISTRO="$(normalize_distro "$id")"
    if [[ "$DISTRO" == "unknown" ]]; then
      if [[ " $id_like " == *" arch "* ]]; then
        DISTRO="arch"
      elif [[ " $id_like " == *" ubuntu "* ]]; then
        DISTRO="ubuntu"
      elif [[ " $id_like " == *" debian "* ]]; then
        DISTRO="debian"
      fi
    fi
  fi

  case "$DISTRO" in
    ubuntu|debian|mint) PKG_FAMILY="apt" ;;
    arch)               PKG_FAMILY="pacman" ;;
    *)                  PKG_FAMILY="unknown" ;;
  esac
}

# ---------------------------------------------------------------------------
# Privilege helper
# ---------------------------------------------------------------------------
run_priv() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s %s\n" "$C_DIM" "$C_RESET" "$*"
    return 0
  fi
  if [[ "${EUID:-$(id -u)}" -eq 0 ]] || [[ "${LINUX_BOOST_NO_SUDO:-0}" -eq 1 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    log_err "Root privileges or sudo required for: $*"
    return 1
  fi
}

run_cmd() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s %s\n" "$C_DIM" "$C_RESET" "$*"
    return 0
  fi
  "$@"
}

# ---------------------------------------------------------------------------
# Baseline management (created ONCE, never overwritten by re-runs)
# ---------------------------------------------------------------------------
ensure_baseline_dir() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    return 0
  fi
  mkdir -p "$BASELINE_DIR" || return 1
  if [[ ! -f "$BASELINE_DIR/created.marker" ]]; then
    {
      echo "version=$VERSION"
      echo "created_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      echo "distro=$DISTRO"
    } > "$BASELINE_DIR/created.marker"
  fi
}

capture_sysctl_baseline() {
  [[ "$DRY_RUN" -eq 1 ]] && return 0
  ensure_baseline_dir || return 1
  local marker="$BASELINE_DIR/sysctl.state"
  [[ -f "$marker" ]] && return 0
  if [[ -f "$SYSCTL_FILE" ]]; then
    echo "existed=1" > "$marker"
    cp "$SYSCTL_FILE" "$BASELINE_DIR/99-linux-boost.conf.orig"
  else
    echo "existed=0" > "$marker"
  fi
}

capture_fstrim_baseline() {
  [[ "$DRY_RUN" -eq 1 ]] && return 0
  ensure_baseline_dir || return 1
  local marker="$BASELINE_DIR/fstrim.state"
  [[ -f "$marker" ]] && return 0
  if command -v systemctl >/dev/null 2>&1; then
    local st
    st="$(systemctl is-enabled fstrim.timer 2>/dev/null || echo "disabled")"
    echo "$st" > "$marker"
  else
    echo "absent" > "$marker"
  fi
}

capture_git_key_baseline() {
  local key="$1"
  [[ "$DRY_RUN" -eq 1 ]] && return 0
  ensure_baseline_dir || return 1
  local file="$BASELINE_DIR/git.tsv"
  touch "$file"
  if awk -F'\t' -v k="$key" '$1 == k { found=1 } END { exit !found }' "$file"; then
    return 0
  fi
  local cur
  if cur="$(git config --global --get "$key" 2>/dev/null)"; then
    printf "%s\t%s\n" "$key" "$cur" >> "$file"
  else
    printf "%s\t__UNSET__\n" "$key" >> "$file"
  fi
}

capture_gsettings_baseline() {
  local schema="$1"
  local key="$2"
  [[ "$DRY_RUN" -eq 1 ]] && return 0
  ensure_baseline_dir || return 1
  local file="$BASELINE_DIR/gsettings.tsv"
  touch "$file"
  local composite="${schema}|${key}"
  if awk -F'\t' -v k="$composite" '$1 == k { found=1 } END { exit !found }' "$file"; then
    return 0
  fi
  local cur
  if cur="$(gsettings get "$schema" "$key" 2>/dev/null)"; then
    printf "%s\t%s\n" "$composite" "$cur" >> "$file"
  fi
}

# ---------------------------------------------------------------------------
# Shell RC marker block helpers (never clobber user content)
# ---------------------------------------------------------------------------
strip_marker_block() {
  local target="$1"
  [[ -f "$target" ]] || return 0
  local tmp="${target}.linux-boost.tmp.$$"
  awk -v s="$MARKER_START" -v e="$MARKER_END" '
    $0 == s { skip=1; next }
    $0 == e { skip=0; next }
    !skip { print }
  ' "$target" > "$tmp" && mv "$tmp" "$target"
}

upsert_marker_block() {
  local target="$1"
  local content="$2"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s update marker block in %s\n" "$C_DIM" "$C_RESET" "$target"
    return 0
  fi
  touch "$target" || return 1
  strip_marker_block "$target" || return 1
  {
    printf "\n%s\n" "$MARKER_START"
    printf "%s\n" "$content"
    printf "%s\n" "$MARKER_END"
  } >> "$target"
}

# ---------------------------------------------------------------------------
# Package installation helper
# ---------------------------------------------------------------------------
APT_UPDATED=0

install_packages() {
  local pkgs=("$@")
  if [[ "${#pkgs[@]}" -eq 0 ]]; then
    return 0
  fi
  if [[ "$PKG_FAMILY" == "apt" ]]; then
    if ! command -v apt-get >/dev/null 2>&1; then
      log_err "apt-get not found on $DISTRO"
      return 1
    fi
    if [[ "$APT_UPDATED" -eq 0 ]]; then
      run_priv env DEBIAN_FRONTEND=noninteractive apt-get update -qq || return 1
      APT_UPDATED=1
    fi
    run_priv env DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}"
  elif [[ "$PKG_FAMILY" == "pacman" ]]; then
    if ! command -v pacman >/dev/null 2>&1; then
      log_err "pacman not found on $DISTRO"
      return 1
    fi
    run_priv pacman -Sy --needed --noconfirm "${pkgs[@]}"
  else
    log_err "Unsupported package manager for distro '$DISTRO'"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Individual tweak implementations
# Return codes: 0 = succeeded, 10 = skipped, other = failed
# ---------------------------------------------------------------------------
tweak_clean_pkg_cache() {
  if [[ "$PKG_FAMILY" == "apt" ]]; then
    command -v apt-get >/dev/null 2>&1 || { log_err "apt-get not found"; return 1; }
    run_priv apt-get clean || return 1
    run_priv env DEBIAN_FRONTEND=noninteractive apt-get autoremove -y || return 1
  elif [[ "$PKG_FAMILY" == "pacman" ]]; then
    command -v pacman >/dev/null 2>&1 || { log_err "pacman not found"; return 1; }
    run_priv pacman -Sc --noconfirm || return 1
  else
    log_err "Unsupported distro '$DISTRO'"
    return 1
  fi
}

tweak_clean_orphans() {
  if [[ "$PKG_FAMILY" == "pacman" ]]; then
    command -v pacman >/dev/null 2>&1 || { log_err "pacman not found"; return 1; }
    local orphans
    orphans="$(pacman -Qtdq 2>/dev/null || true)"
    if [[ -z "$orphans" ]]; then
      log_skip "No orphan packages found"
      return 10
    fi
    # shellcheck disable=SC2086
    run_priv pacman -Rns --noconfirm $orphans
  elif [[ "$PKG_FAMILY" == "apt" ]]; then
    command -v apt-get >/dev/null 2>&1 || { log_err "apt-get not found"; return 1; }
    run_priv env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
  else
    log_err "Unsupported distro '$DISTRO'"
    return 1
  fi
}

tweak_clean_journal() {
  if ! command -v journalctl >/dev/null 2>&1; then
    log_skip "journalctl not available"
    return 10
  fi
  run_priv journalctl --vacuum-time=7d
}

tweak_clean_thumbnails() {
  local dir="$HOME/.cache/thumbnails"
  if [[ ! -d "$dir" ]]; then
    log_skip "Thumbnail cache directory does not exist ($dir)"
    return 10
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s find %s -mindepth 1 -delete\n" "$C_DIM" "$C_RESET" "$dir"
    return 0
  fi
  find "$dir" -mindepth 1 -delete
}

tweak_clean_trash() {
  local dir="$HOME/.local/share/Trash"
  if [[ ! -d "$dir" ]]; then
    log_skip "Trash directory does not exist ($dir)"
    return 10
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s clean %s/files and %s/info\n" "$C_DIM" "$C_RESET" "$dir" "$dir"
    return 0
  fi
  local sub
  for sub in files info; do
    if [[ -d "$dir/$sub" ]]; then
      find "$dir/$sub" -mindepth 1 -delete || return 1
    fi
  done
}

tweak_pkg_core_net() {
  install_packages git curl wget unzip jq
}

tweak_pkg_build() {
  if [[ "$PKG_FAMILY" == "apt" ]]; then
    install_packages build-essential
  elif [[ "$PKG_FAMILY" == "pacman" ]]; then
    install_packages base-devel
  else
    return 1
  fi
}

tweak_pkg_search() {
  if [[ "$PKG_FAMILY" == "apt" ]]; then
    install_packages ripgrep fd-find fzf
  elif [[ "$PKG_FAMILY" == "pacman" ]]; then
    install_packages ripgrep fd fzf
  else
    return 1
  fi
}

tweak_pkg_monitor() {
  install_packages htop tmux
}

tweak_pkg_python() {
  if [[ "$PKG_FAMILY" == "apt" ]]; then
    install_packages python3 python3-pip python3-venv
  elif [[ "$PKG_FAMILY" == "pacman" ]]; then
    install_packages python python-pip
  else
    return 1
  fi
}

tweak_pkg_node() {
  install_packages nodejs npm
}

write_sysctl_kv() {
  local key="$1"
  local val="$2"
  capture_sysctl_baseline || return 1
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "  %s[dry-run]%s set %s = %s in %s\n" "$C_DIM" "$C_RESET" "$key" "$val" "$SYSCTL_FILE"
    return 0
  fi
  run_priv mkdir -p "$SYSCTL_DIR" || return 1
  local tmp="/tmp/linux-boost-sysctl.$$"
  if [[ -f "$SYSCTL_FILE" ]]; then
    awk -v k="$key" -F'[= ]+' '$1 != k { print }' "$SYSCTL_FILE" > "$tmp"
  else
    echo "# Managed by linux-boost (remove safely with linux-boost --restore)" > "$tmp"
  fi
  echo "${key} = ${val}" >> "$tmp"
  run_priv cp "$tmp" "$SYSCTL_FILE"
  local rc=$?
  rm -f "$tmp"
  [[ $rc -eq 0 ]] || return 1
  if command -v sysctl >/dev/null 2>&1; then
    run_priv sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || true
  fi
}

tweak_opt_swappiness() {
  write_sysctl_kv "vm.swappiness" "10"
}

tweak_opt_inotify() {
  write_sysctl_kv "fs.inotify.max_user_watches" "524288"
}

tweak_opt_fstrim() {
  if ! command -v systemctl >/dev/null 2>&1; then
    log_skip "systemctl not available"
    return 10
  fi
  capture_fstrim_baseline || return 1
  run_priv systemctl enable --now fstrim.timer
}

tweak_ux_shell_rc() {
  ensure_baseline_dir || return 1
  local block
  block='export HISTSIZE=10000
export HISTFILESIZE=20000
export HISTCONTROL=ignoreboth:erasedups
alias ll="ls -alFh"
alias la="ls -A"
alias gs="git status -sb"
alias ..="cd .."'

  local updated=0
  local rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    if [[ -f "$rc" ]] || [[ "$rc" == "$HOME/.bashrc" ]]; then
      upsert_marker_block "$rc" "$block" || return 1
      updated=1
    fi
  done
  [[ "$updated" -eq 1 ]] || return 10
}

tweak_ux_git_defaults() {
  if ! command -v git >/dev/null 2>&1; then
    log_skip "git is not installed"
    return 10
  fi
  local pairs=(
    "init.defaultBranch=main"
    "pull.rebase=false"
    "core.autocrlf=input"
    "color.ui=auto"
  )
  local p k v
  for p in "${pairs[@]}"; do
    k="${p%%=*}"
    v="${p#*=}"
    capture_git_key_baseline "$k" || return 1
    run_cmd git config --global "$k" "$v" || return 1
  done
}

tweak_ux_desktop_ui() {
  if ! command -v gsettings >/dev/null 2>&1; then
    log_skip "gsettings not installed (headless or non-GNOME/Cinnamon desktop)"
    return 10
  fi
  local schemas
  schemas="$(gsettings list-schemas 2>/dev/null || true)"
  local applied=0

  if printf "%s\n" "$schemas" | grep -Fxq "org.gnome.desktop.interface"; then
    capture_gsettings_baseline "org.gnome.desktop.interface" "clock-show-seconds" || return 1
    run_cmd gsettings set org.gnome.desktop.interface clock-show-seconds true || return 1
    capture_gsettings_baseline "org.gnome.desktop.interface" "show-battery-percentage" || return 1
    run_cmd gsettings set org.gnome.desktop.interface show-battery-percentage true || return 1
    applied=1
  fi

  if printf "%s\n" "$schemas" | grep -Fxq "org.cinnamon.desktop.interface"; then
    capture_gsettings_baseline "org.cinnamon.desktop.interface" "clock-show-seconds" || return 1
    run_cmd gsettings set org.cinnamon.desktop.interface clock-show-seconds true || return 1
    applied=1
  fi

  if [[ "$applied" -eq 0 ]]; then
    log_skip "No supported GNOME/Cinnamon gsettings schema found"
    return 10
  fi
}

# ---------------------------------------------------------------------------
# Presets & selection
# ---------------------------------------------------------------------------
apply_preset() {
  local name="${1,,}"
  local id
  for id in "${ITEM_IDS[@]}"; do
    SELECTED[$id]=0
  done

  case "$name" in
    none)
      ;;
    cleanup)
      SELECTED[clean_pkg_cache]=1
      SELECTED[clean_journal]=1
      SELECTED[clean_thumbnails]=1
      ;;
    minimal)
      SELECTED[clean_pkg_cache]=1
      SELECTED[clean_thumbnails]=1
      SELECTED[opt_swappiness]=1
      SELECTED[ux_shell_rc]=1
      ;;
    developer)
      SELECTED[clean_pkg_cache]=1
      SELECTED[clean_journal]=1
      SELECTED[clean_thumbnails]=1
      SELECTED[pkg_core_net]=1
      SELECTED[pkg_build]=1
      SELECTED[pkg_search]=1
      SELECTED[pkg_monitor]=1
      SELECTED[pkg_python]=1
      SELECTED[pkg_node]=1
      SELECTED[opt_swappiness]=1
      SELECTED[opt_inotify]=1
      SELECTED[ux_shell_rc]=1
      SELECTED[ux_git_defaults]=1
      ;;
    full)
      for id in "${ITEM_IDS[@]}"; do
        if [[ "$id" == "clean_orphans" || "$id" == "clean_trash" ]]; then
          SELECTED[$id]=0
        else
          SELECTED[$id]=1
        fi
      done
      ;;
    *)
      log_err "Unknown preset: '$name' (valid: cleanup, minimal, developer, full, none)"
      return 1
      ;;
  esac
}

select_items_csv() {
  local csv="$1"
  local IFS=','
  local tokens=()
  read -r -a tokens <<< "$csv"
  local tok idx
  for tok in "${tokens[@]}"; do
    tok="${tok// /}"
    [[ -z "$tok" ]] && continue
    if [[ "$tok" =~ ^[0-9]+$ ]]; then
      idx=$((tok - 1))
      if (( idx >= 0 && idx < ${#ITEM_IDS[@]} )); then
        SELECTED[${ITEM_IDS[$idx]}]=1
      else
        log_err "Invalid item number: $tok"
        return 1
      fi
    elif [[ -n "${ITEM_LABEL[$tok]+x}" ]]; then
      SELECTED[$tok]=1
    else
      log_err "Unknown item id: $tok"
      return 1
    fi
  done
}

toggle_category() {
  local cat="$1"
  local all_on=1 id
  for id in "${ITEM_IDS[@]}"; do
    if [[ "${ITEM_CAT[$id]}" == "$cat" && "${SELECTED[$id]}" -eq 0 ]]; then
      all_on=0
      break
    fi
  done
  local new_val=1
  [[ "$all_on" -eq 1 ]] && new_val=0
  for id in "${ITEM_IDS[@]}"; do
    if [[ "${ITEM_CAT[$id]}" == "$cat" ]]; then
      SELECTED[$id]=$new_val
    fi
  done
}

count_selected() {
  local c=0 id
  for id in "${ITEM_IDS[@]}"; do
    (( c += SELECTED[$id] ))
  done
  echo "$c"
}

# ---------------------------------------------------------------------------
# Run selected tweaks
# ---------------------------------------------------------------------------
run_selected() {
  local total
  total="$(count_selected)"
  if [[ "$total" -eq 0 ]]; then
    log_skip "No items selected. Nothing to run."
    return 0
  fi

  SUCCEEDED=0
  SKIPPED=0
  FAILED=0

  log_info "Running $total selected item(s) on $DISTRO ($PKG_FAMILY) [dry-run=$DRY_RUN]"
  local id rc
  for id in "${ITEM_IDS[@]}"; do
    [[ "${SELECTED[$id]}" -eq 1 ]] || continue
    printf "\n%s==> %s%s\n" "$C_BOLD" "${ITEM_LABEL[$id]}" "$C_RESET"
    "tweak_${id}"
    rc=$?
    if [[ "$rc" -eq 0 ]]; then
      (( SUCCEEDED += 1 ))
      log_ok "$id"
    elif [[ "$rc" -eq 10 ]]; then
      (( SKIPPED += 1 ))
    else
      (( FAILED += 1 ))
      log_err "$id failed (exit $rc)"
    fi
  done

  printf "\n%sSummary:%s succeeded=%d skipped=%d failed=%d\n" \
    "$C_BOLD" "$C_RESET" "$SUCCEEDED" "$SKIPPED" "$FAILED"

  [[ "$FAILED" -eq 0 ]]
}

# ---------------------------------------------------------------------------
# Restore baseline
# ---------------------------------------------------------------------------
do_restore() {
  SUCCEEDED=0
  SKIPPED=0
  FAILED=0

  if [[ ! -d "$BASELINE_DIR" ]]; then
    log_skip "No baseline found at $BASELINE_DIR — nothing to restore."
    return 0
  fi

  log_info "Restoring baseline from $BASELINE_DIR [dry-run=$DRY_RUN]"

  # 1. Sysctl drop-in
  if [[ -f "$BASELINE_DIR/sysctl.state" ]]; then
    local existed
    existed="$(awk -F= '$1=="existed"{print $2}' "$BASELINE_DIR/sysctl.state")"
    if [[ "$existed" == "1" && -f "$BASELINE_DIR/99-linux-boost.conf.orig" ]]; then
      if run_priv cp "$BASELINE_DIR/99-linux-boost.conf.orig" "$SYSCTL_FILE"; then
        (( SUCCEEDED += 1 ))
        log_ok "Restored original $SYSCTL_FILE"
      else
        (( FAILED += 1 ))
        log_err "Failed to restore $SYSCTL_FILE"
      fi
    else
      if [[ -f "$SYSCTL_FILE" ]]; then
        if run_priv rm -f "$SYSCTL_FILE"; then
          (( SUCCEEDED += 1 ))
          log_ok "Removed $SYSCTL_FILE"
        else
          (( FAILED += 1 ))
          log_err "Failed to remove $SYSCTL_FILE"
        fi
      else
        (( SKIPPED += 1 ))
        log_skip "$SYSCTL_FILE already absent"
      fi
    fi
    if command -v sysctl >/dev/null 2>&1; then
      run_priv sysctl --system >/dev/null 2>&1 || true
    fi
  fi

  # 2. fstrim.timer
  if [[ -f "$BASELINE_DIR/fstrim.state" ]]; then
    local orig_fstrim
    orig_fstrim="$(cat "$BASELINE_DIR/fstrim.state")"
    if [[ "$orig_fstrim" != "enabled" && "$orig_fstrim" != "absent" ]] && command -v systemctl >/dev/null 2>&1; then
      if run_priv systemctl disable --now fstrim.timer; then
        (( SUCCEEDED += 1 ))
        log_ok "Disabled fstrim.timer (was: $orig_fstrim)"
      else
        (( FAILED += 1 ))
        log_err "Failed to disable fstrim.timer"
      fi
    else
      (( SKIPPED += 1 ))
      log_skip "fstrim.timer left unchanged (original state: $orig_fstrim)"
    fi
  fi

  # 3. Shell RC marker blocks
  local rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    if [[ -f "$rc" ]] && grep -Fq "$MARKER_START" "$rc"; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        printf "  %s[dry-run]%s strip linux-boost block from %s\n" "$C_DIM" "$C_RESET" "$rc"
        (( SUCCEEDED += 1 ))
      elif strip_marker_block "$rc"; then
        (( SUCCEEDED += 1 ))
        log_ok "Removed linux-boost block from $rc"
      else
        (( FAILED += 1 ))
        log_err "Failed to clean $rc"
      fi
    fi
  done

  # 4. Git defaults
  if [[ -f "$BASELINE_DIR/git.tsv" ]] && command -v git >/dev/null 2>&1; then
    while IFS=$'\t' read -r k v; do
      [[ -z "$k" ]] && continue
      if [[ "$v" == "__UNSET__" ]]; then
        if run_cmd git config --global --unset "$k" 2>/dev/null || [[ "$DRY_RUN" -eq 1 ]]; then
          (( SUCCEEDED += 1 ))
          log_ok "Unset git $k"
        else
          (( SKIPPED += 1 ))
          log_skip "git $k already unset"
        fi
      else
        if run_cmd git config --global "$k" "$v"; then
          (( SUCCEEDED += 1 ))
          log_ok "Restored git $k = $v"
        else
          (( FAILED += 1 ))
          log_err "Failed to restore git $k"
        fi
      fi
    done < "$BASELINE_DIR/git.tsv"
  fi

  # 5. gsettings
  if [[ -f "$BASELINE_DIR/gsettings.tsv" ]] && command -v gsettings >/dev/null 2>&1; then
    while IFS=$'\t' read -r comp val; do
      [[ -z "$comp" ]] && continue
      local schema="${comp%%|*}"
      local key="${comp#*|}"
      if run_cmd gsettings set "$schema" "$key" "$val"; then
        (( SUCCEEDED += 1 ))
        log_ok "Restored gsettings $schema $key = $val"
      else
        (( FAILED += 1 ))
        log_err "Failed to restore gsettings $schema $key"
      fi
    done < "$BASELINE_DIR/gsettings.tsv"
  fi

  printf "\n%sRestore summary:%s succeeded=%d skipped=%d failed=%d\n" \
    "$C_BOLD" "$C_RESET" "$SUCCEEDED" "$SKIPPED" "$FAILED"
  [[ "$FAILED" -eq 0 ]]
}

# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------
do_status() {
  printf "%slinux-boost v%s%s\n" "$C_BOLD" "$VERSION" "$C_RESET"
  printf "Distro:       %s (package family: %s)\n" "$DISTRO" "$PKG_FAMILY"
  printf "State dir:    %s\n" "$STATE_DIR"
  if [[ -f "$BASELINE_DIR/created.marker" ]]; then
    printf "Baseline:     present (%s)\n" "$(grep '^created_at=' "$BASELINE_DIR/created.marker" | cut -d= -f2-)"
  else
    printf "Baseline:     not created yet\n"
  fi
  if [[ -f "$SYSCTL_FILE" ]]; then
    printf "Sysctl file:  present (%s)\n" "$SYSCTL_FILE"
  else
    printf "Sysctl file:  not present\n"
  fi
  local rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    if [[ -f "$rc" ]] && grep -Fq "$MARKER_START" "$rc"; then
      printf "Shell block:  present in %s\n" "$rc"
    fi
  done
}

# ---------------------------------------------------------------------------
# Interactive MakuTweaker-style menu
# ---------------------------------------------------------------------------
print_menu() {
  printf "\n%s=== linux-boost v%s | Distro: %s (%s) ===%s\n" \
    "$C_BOLD" "$VERSION" "$DISTRO" "$PKG_FAMILY" "$C_RESET"
  local cat i=1 id box
  for cat in 1 2 3 4; do
    printf "\n%s[C%d] %s%s\n" "$C_CYAN" "$cat" "${CAT_NAMES[$cat]}" "$C_RESET"
    i=1
    for id in "${ITEM_IDS[@]}"; do
      if [[ "${ITEM_CAT[$id]}" == "$cat" ]]; then
        if [[ "${SELECTED[$id]}" -eq 1 ]]; then
          box="${C_GREEN}[x]${C_RESET}"
        else
          box="[ ]"
        fi
        printf "  %2d. %s %s\n" "$i" "$box" "${ITEM_LABEL[$id]}"
      fi
      (( i += 1 ))
    done
  done
  printf "\nSelected: %d/%d\n" "$(count_selected)" "${#ITEM_IDS[@]}"
  printf "Commands: <numbers> toggle | c1..c4 category | p <cleanup|minimal|developer|full|none>\n"
  printf "          v preview (dry-run) | r run selected | s status | u restore | q quit\n"
}

interactive_menu() {
  while true; do
    print_menu
    printf "> "
    local line
    if ! IFS= read -r line; then
      echo ""
      break
    fi
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && continue

    case "${line,,}" in
      q|quit|exit)
        log_info "Exiting without running further changes."
        break
        ;;
      s|status)
        do_status
        ;;
      u|restore)
        do_restore
        ;;
      v|preview)
        local prev_dry="$DRY_RUN"
        DRY_RUN=1
        run_selected
        DRY_RUN="$prev_dry"
        ;;
      r|run)
        if [[ "$(count_selected)" -eq 0 ]]; then
          log_skip "Select at least one item first."
          continue
        fi
        if [[ "$AUTO_YES" -eq 0 ]]; then
          printf "Run %d selected item(s)? [y/N] " "$(count_selected)"
          local ans
          IFS= read -r ans || true
          [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]] || { log_skip "Cancelled."; continue; }
        fi
        run_selected
        ;;
      c1|c2|c3|c4)
        toggle_category "${line:1:1}"
        ;;
      p\ *)
        local pname="${line#p }"
        pname="${pname#P }"
        apply_preset "$pname" || true
        ;;
      *)
        local cleaned="${line//,/ }"
        local tok idx
        for tok in $cleaned; do
          if [[ "$tok" =~ ^[0-9]+$ ]]; then
            idx=$((tok - 1))
            if (( idx >= 0 && idx < ${#ITEM_IDS[@]} )); then
              local tid="${ITEM_IDS[$idx]}"
              if [[ "${SELECTED[$tid]}" -eq 1 ]]; then
                SELECTED[$tid]=0
              else
                SELECTED[$tid]=1
              fi
            else
              log_err "Number out of range: $tok"
            fi
          else
            log_err "Unknown command: $tok"
          fi
        done
        ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Usage & CLI parsing
# ---------------------------------------------------------------------------
usage() {
  cat <<EOF
linux-boost v$VERSION — Interactive system tweaker for Ubuntu, Debian, Linux Mint, and Arch Linux

Usage:
  linux-boost.sh [options]

Options:
  --preset <name>     Select preset: cleanup, minimal, developer, full, none
  --items <list>      Comma-separated item numbers or IDs to select
  --dry-run           Preview actions without modifying the system
  --yes               Skip confirmation prompt (for non-interactive runs)
  --restore           Restore original pre-tweaker baseline
  --status            Show detected distro, baseline, and applied state
  --distro <name>     Override distro detection (ubuntu|debian|mint|arch)
  -h, --help          Show this help
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run)   DRY_RUN=1; shift ;;
      --yes|-y)    AUTO_YES=1; shift ;;
      --restore)   ACTION="restore"; shift ;;
      --status)    ACTION="status"; shift ;;
      --preset)
        [[ $# -ge 2 ]] || { log_err "--preset requires an argument"; exit 2; }
        PRESET="$2"; shift 2 ;;
      --items)
        [[ $# -ge 2 ]] || { log_err "--items requires an argument"; exit 2; }
        ITEMS_ARG="$2"; shift 2 ;;
      --distro)
        [[ $# -ge 2 ]] || { log_err "--distro requires an argument"; exit 2; }
        DISTRO_OVERRIDE="$2"; shift 2 ;;
      -h|--help)   usage; exit 0 ;;
      *)
        log_err "Unknown option: $1"
        usage >&2
        exit 2 ;;
    esac
  done
}

main() {
  parse_args "$@"
  detect_distro

  if [[ "$ACTION" == "status" ]]; then
    do_status
    exit 0
  fi

  if [[ "$ACTION" == "restore" ]]; then
    do_restore
    exit $?
  fi

  if [[ -n "$PRESET" ]]; then
    apply_preset "$PRESET" || exit 2
  fi
  if [[ -n "$ITEMS_ARG" ]]; then
    select_items_csv "$ITEMS_ARG" || exit 2
  fi

  if [[ -n "$PRESET" || -n "$ITEMS_ARG" ]]; then
    if [[ "$DRY_RUN" -eq 0 && "$AUTO_YES" -eq 0 ]]; then
      printf "Apply %d selected item(s) on %s? [y/N] " "$(count_selected)" "$DISTRO"
      local ans=""
      IFS= read -r ans || true
      if [[ "${ans,,}" != "y" && "${ans,,}" != "yes" ]]; then
        log_skip "Cancelled."
        exit 0
      fi
    fi
    run_selected
    exit $?
  fi

  interactive_menu
}

main "$@"
