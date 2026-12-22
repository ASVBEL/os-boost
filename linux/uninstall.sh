#!/usr/bin/env bash
# Safe uninstaller for linux-boost with strict path validation.
set -euo pipefail

PURGE=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --purge)   PURGE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help)
      echo "Usage: uninstall.sh [--purge] [--dry-run]"
      echo "  --purge    Also remove ~/.linux-boost state & baseline directory"
      echo "  --dry-run  Print what would be removed without deleting"
      exit 0 ;;
    *)
      echo "[FAIL] Unknown option: $1" >&2
      exit 2 ;;
  esac
done

validate_safe_target() {
  local target="$1"
  local expected_prefix="$2"

  if [[ -z "${HOME:-}" || "$HOME" == "/" ]]; then
    echo "[FAIL] Invalid HOME='$HOME'" >&2
    return 1
  fi
  if [[ -z "$target" || "$target" == "/" || "$target" == "$HOME" ]]; then
    echo "[FAIL] Refusing to remove unsafe path: '$target'" >&2
    return 1
  fi
  if [[ "$target" == *".."* ]]; then
    echo "[FAIL] Refusing path containing '..': '$target'" >&2
    return 1
  fi
  case "$target" in
    "$expected_prefix"*) ;;
    *)
      echo "[FAIL] Path '$target' is outside expected prefix '$expected_prefix'" >&2
      return 1 ;;
  esac
}

remove_path() {
  local target="$1"
  local expected_prefix="$2"
  validate_safe_target "$target" "$expected_prefix" || exit 1

  if [[ ! -e "$target" && ! -L "$target" ]]; then
    echo "[SKIP] Not found: $target"
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] rm -rf $target"
  else
    rm -rf "$target"
    echo "[OK] Removed: $target"
  fi
}

BIN_LINK="${LINUX_BOOST_BIN_LINK:-$HOME/.local/bin/linux-boost}"
STATE_DIR="${LINUX_BOOST_STATE_DIR:-$HOME/.linux-boost}"

remove_path "$BIN_LINK" "$HOME/"

if [[ "$PURGE" -eq 1 ]]; then
  remove_path "$STATE_DIR" "$HOME/"
else
  echo "[INFO] State & baseline kept at $STATE_DIR (use --purge to remove)."
fi
