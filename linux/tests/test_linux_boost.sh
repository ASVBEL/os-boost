#!/usr/bin/env bash
# Automated sandbox test suite for linux-boost.sh and uninstall.sh
# Simulates Ubuntu, Debian, Linux Mint, and Arch Linux with mocked binaries.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT_DIR/linux-boost.sh"
UNINSTALL="$ROOT_DIR/uninstall.sh"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  [PASS] $msg"
    (( PASS += 1 ))
  else
    echo "  [FAIL] $msg (expected='$expected', actual='$actual')" >&2
    (( FAIL += 1 ))
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    echo "  [PASS] $msg"
    (( PASS += 1 ))
  else
    echo "  [FAIL] $msg (missing '$needle')" >&2
    (( FAIL += 1 ))
  fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "  [PASS] $msg"
    (( PASS += 1 ))
  else
    echo "  [FAIL] $msg (unexpected '$needle')" >&2
    (( FAIL += 1 ))
  fi
}

setup_sandbox() {
  local distro="$1"
  SANDBOX="$(mktemp -d)"
  MOCK_BIN="$SANDBOX/bin"
  MOCK_LOG="$SANDBOX/commands.log"
  MOCK_HOME="$SANDBOX/home"
  MOCK_SYSCTL="$SANDBOX/sysctl.d"
  MOCK_OS="$SANDBOX/os-release"
  MOCK_GSETTINGS_DB="$SANDBOX/gsettings.db"

  mkdir -p "$MOCK_BIN" "$MOCK_HOME/.cache/thumbnails" "$MOCK_HOME/.local/share/Trash/files" "$MOCK_HOME/.local/share/Trash/info" "$MOCK_HOME/.local/bin" "$MOCK_SYSCTL"
  touch "$MOCK_LOG"
  echo "thumb" > "$MOCK_HOME/.cache/thumbnails/a.png"
  echo "trash" > "$MOCK_HOME/.local/share/Trash/files/old.txt"
  echo "export USER_CUSTOM_LINE=1" > "$MOCK_HOME/.bashrc"
  echo "export USER_ZSH_LINE=1" > "$MOCK_HOME/.zshrc"

  case "$distro" in
    ubuntu) printf 'ID=ubuntu\nID_LIKE=debian\n' > "$MOCK_OS" ;;
    debian) printf 'ID=debian\n' > "$MOCK_OS" ;;
    mint)   printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\n' > "$MOCK_OS" ;;
    arch)   printf 'ID=arch\n' > "$MOCK_OS" ;;
  esac

  cat > "$MOCK_BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
echo "apt-get $*" >> "$MOCK_LOG"
if [[ "${MOCK_FAIL_APT:-0}" -eq 1 ]]; then exit 42; fi
exit 0
EOF

  cat > "$MOCK_BIN/pacman" <<'EOF'
#!/usr/bin/env bash
echo "pacman $*" >> "$MOCK_LOG"
if [[ "$1" == "-Qtdq" ]]; then
  printf "%s\n" "${MOCK_ORPHANS:-}"
  exit 0
fi
if [[ "${MOCK_FAIL_PACMAN:-0}" -eq 1 ]]; then exit 43; fi
exit 0
EOF

  cat > "$MOCK_BIN/journalctl" <<'EOF'
#!/usr/bin/env bash
echo "journalctl $*" >> "$MOCK_LOG"
exit 0
EOF

  cat > "$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
if [[ "$1" == "is-enabled" ]]; then
  echo "disabled"
  exit 1
fi
exit 0
EOF

  cat > "$MOCK_BIN/sysctl" <<'EOF'
#!/usr/bin/env bash
echo "sysctl $*" >> "$MOCK_LOG"
exit 0
EOF

  cat > "$MOCK_BIN/gsettings" <<'EOF'
#!/usr/bin/env bash
echo "gsettings $*" >> "$MOCK_LOG"
if [[ "$1" == "list-schemas" ]]; then
  echo "org.gnome.desktop.interface"
  exit 0
elif [[ "$1" == "get" ]]; then
  grep "^$2|$3=" "$MOCK_GSETTINGS_DB" 2>/dev/null | cut -d= -f2- || echo "false"
  exit 0
elif [[ "$1" == "set" ]]; then
  grep -v "^$2|$3=" "$MOCK_GSETTINGS_DB" 2>/dev/null > "$MOCK_GSETTINGS_DB.tmp" || true
  echo "$2|$3=$4" >> "$MOCK_GSETTINGS_DB.tmp"
  mv "$MOCK_GSETTINGS_DB.tmp" "$MOCK_GSETTINGS_DB"
  exit 0
fi
exit 0
EOF

  chmod +x "$MOCK_BIN"/*
  echo "org.gnome.desktop.interface|clock-show-seconds=false" > "$MOCK_GSETTINGS_DB"
  echo "org.gnome.desktop.interface|show-battery-percentage=false" >> "$MOCK_GSETTINGS_DB"

  export HOME="$MOCK_HOME"
  export MOCK_LOG
  export MOCK_GSETTINGS_DB
  export LINUX_BOOST_STATE_DIR="$MOCK_HOME/.linux-boost"
  export LINUX_BOOST_SYSCTL_DIR="$MOCK_SYSCTL"
  export LINUX_BOOST_OS_RELEASE="$MOCK_OS"
  export LINUX_BOOST_NO_SUDO=1
  export PATH="$MOCK_BIN:/usr/bin:/bin"
}

cleanup_sandbox() {
  [[ -n "${SANDBOX:-}" && -d "$SANDBOX" ]] && rm -rf "$SANDBOX"
}

echo "=== 1. Syntax checks ==="
bash -n "$SCRIPT" && echo "  [PASS] bash -n linux-boost.sh" && (( PASS += 1 ))
bash -n "$UNINSTALL" && echo "  [PASS] bash -n uninstall.sh" && (( PASS += 1 ))

echo "=== 2. Distro detection & dry-run across Ubuntu, Debian, Mint, Arch ==="
for d in ubuntu debian mint arch; do
  setup_sandbox "$d"
  out="$("$SCRIPT" --status)"
  assert_contains "$out" "Distro:       $d" "detects $d from os-release"
  dry="$("$SCRIPT" --dry-run --preset developer --yes)"
  assert_contains "$dry" "[dry-run]" "$d dry-run prints dry-run actions"
  assert_eq "0" "$(wc -l < "$MOCK_LOG" | tr -d ' ')" "$d dry-run invokes zero system commands"
  if [[ "$d" == "arch" ]]; then
    assert_contains "$dry" "pacman -Sy --needed --noconfirm base-devel" "arch maps build toolchain to base-devel"
    assert_contains "$dry" "pacman -Sy --needed --noconfirm ripgrep fd fzf" "arch maps fd-find to fd"
  else
    assert_contains "$dry" "apt-get install -y build-essential" "$d maps build toolchain to build-essential"
    assert_contains "$dry" "apt-get install -y ripgrep fd-find fzf" "$d maps fd to fd-find"
  fi
  cleanup_sandbox
done

echo "=== 3. Full apply, idempotent re-run preserving baseline, and full restore (Ubuntu) ==="
setup_sandbox "ubuntu"
git config --global init.defaultBranch legacy-master

apply1="$("$SCRIPT" --preset full --yes)"
assert_contains "$apply1" "failed=0" "Ubuntu full preset apply has 0 failures"
assert_eq "1" "$([[ -f "$MOCK_SYSCTL/99-linux-boost.conf" ]] && echo 1 || echo 0)" "sysctl drop-in created"
assert_contains "$(cat "$MOCK_SYSCTL/99-linux-boost.conf")" "vm.swappiness = 10" "swappiness written"
assert_contains "$(cat "$MOCK_SYSCTL/99-linux-boost.conf")" "fs.inotify.max_user_watches = 524288" "inotify written"
assert_eq "0" "$(find "$MOCK_HOME/.cache/thumbnails" -mindepth 1 | wc -l | tr -d ' ')" "thumbnails cleaned"
assert_eq "1" "$([[ -f "$MOCK_HOME/.local/share/Trash/files/old.txt" ]] && echo 1 || echo 0)" "Trash untouched by full preset (opt-in)"
assert_contains "$(cat "$MOCK_HOME/.bashrc")" "# >>> linux-boost >>>" ".bashrc has marker block"
assert_contains "$(cat "$MOCK_HOME/.bashrc")" "export USER_CUSTOM_LINE=1" ".bashrc preserved user line"
assert_eq "main" "$(git config --global --get init.defaultBranch)" "git defaultBranch set to main"

# User adds another custom line AFTER first run
echo "export USER_ADDED_LATER=1" >> "$MOCK_HOME/.bashrc"
baseline_ts="$(grep '^created_at=' "$MOCK_HOME/.linux-boost/baseline/created.marker")"

# Re-run must NOT overwrite baseline
"$SCRIPT" --preset full --yes >/dev/null
assert_eq "$baseline_ts" "$(grep '^created_at=' "$MOCK_HOME/.linux-boost/baseline/created.marker")" "re-run preserves original baseline timestamp"
assert_contains "$(cat "$MOCK_HOME/.linux-boost/baseline/git.tsv")" $'init.defaultBranch\tlegacy-master' "re-run preserves original git baseline"

# Restore must revert everything cleanly while keeping user lines
rest="$("$SCRIPT" --restore)"
assert_contains "$rest" "failed=0" "restore succeeded with 0 failures"
assert_eq "0" "$([[ -f "$MOCK_SYSCTL/99-linux-boost.conf" ]] && echo 1 || echo 0)" "sysctl drop-in removed on restore"
assert_not_contains "$(cat "$MOCK_HOME/.bashrc")" "# >>> linux-boost >>>" ".bashrc marker block stripped"
assert_contains "$(cat "$MOCK_HOME/.bashrc")" "export USER_CUSTOM_LINE=1" ".bashrc kept original user line"
assert_contains "$(cat "$MOCK_HOME/.bashrc")" "export USER_ADDED_LATER=1" ".bashrc kept user line added after tweak"
assert_eq "legacy-master" "$(git config --global --get init.defaultBranch)" "git defaultBranch restored to legacy-master"
assert_eq "false" "$(grep '^org.gnome.desktop.interface|clock-show-seconds=' "$MOCK_GSETTINGS_DB" | cut -d= -f2-)" "gsettings clock-show-seconds restored"
cleanup_sandbox

echo "=== 4. Arch orphan cleanup & error counting ==="
setup_sandbox "arch"
export MOCK_ORPHANS="oldpkg1 oldpkg2"
"$SCRIPT" --items clean_orphans --yes >/dev/null
assert_contains "$(cat "$MOCK_LOG")" "pacman -Rns --noconfirm oldpkg1 oldpkg2" "Arch removes listed orphans when explicitly selected"

export MOCK_FAIL_PACMAN=1
set +e
fail_out="$("$SCRIPT" --items clean_pkg_cache,opt_swappiness --yes 2>&1)"
fail_rc=$?
set -e
assert_eq "1" "$fail_rc" "non-zero exit code when a tweak fails"
assert_contains "$fail_out" "succeeded=1 skipped=0 failed=1" "accurate succeeded/skipped/failed counts"
cleanup_sandbox

echo "=== 5. Interactive menu smoke test ==="
setup_sandbox "debian"
menu_out="$(printf '1 12\nv\nq\n' | "$SCRIPT")"
assert_contains "$menu_out" "Selected: 2/17" "interactive toggle updates selection count"
assert_contains "$menu_out" "[dry-run] apt-get clean" "interactive preview runs dry-run"
cleanup_sandbox

echo "=== 6. Safe uninstall.sh validation ==="
setup_sandbox "ubuntu"
touch "$MOCK_HOME/.local/bin/linux-boost"
mkdir -p "$MOCK_HOME/.linux-boost"

set +e
bad_out="$(LINUX_BOOST_BIN_LINK="/tmp/outside-home" "$UNINSTALL" 2>&1)"
bad_rc=$?
set -e
assert_eq "1" "$bad_rc" "uninstall refuses path outside HOME"
assert_contains "$bad_out" "outside expected prefix" "uninstall explains path refusal"

"$UNINSTALL" >/dev/null
assert_eq "0" "$([[ -e "$MOCK_HOME/.local/bin/linux-boost" ]] && echo 1 || echo 0)" "uninstall removes bin link"
assert_eq "1" "$([[ -d "$MOCK_HOME/.linux-boost" ]] && echo 1 || echo 0)" "uninstall preserves state without --purge"

"$UNINSTALL" --purge >/dev/null
assert_eq "0" "$([[ -d "$MOCK_HOME/.linux-boost" ]] && echo 1 || echo 0)" "uninstall --purge removes state dir"
cleanup_sandbox

echo ""
echo "=== TEST RESULT: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
