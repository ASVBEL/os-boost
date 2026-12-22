#!/usr/bin/env bash
# os-boost unified launcher for Linux (Ubuntu, Debian, Linux Mint, Arch Linux)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$(uname -s)" == "Darwin" ]]; then
  echo "[INFO] macOS detected. Use our companion macOS tweaker: https://github.com/ASVBEL/mac-boost"
  exit 0
fi

# If arguments were passed, forward directly to linux/linux-boost.sh
if [[ $# -gt 0 ]]; then
  exec "$ROOT_DIR/linux/linux-boost.sh" "$@"
fi

echo "=== os-boost | Choose your Linux distro ==="
echo "  1. Auto-detect from /etc/os-release (recommended)"
echo "  2. Ubuntu"
echo "  3. Debian"
echo "  4. Linux Mint"
echo "  5. Arch Linux"
echo "  q. Quit"
printf "> "
IFS= read -r choice || exit 0

case "$choice" in
  1|"") exec "$ROOT_DIR/linux/linux-boost.sh" ;;
  2)    exec "$ROOT_DIR/linux/linux-boost.sh" --distro ubuntu ;;
  3)    exec "$ROOT_DIR/linux/linux-boost.sh" --distro debian ;;
  4)    exec "$ROOT_DIR/linux/linux-boost.sh" --distro mint ;;
  5)    exec "$ROOT_DIR/linux/linux-boost.sh" --distro arch ;;
  q|Q)  exit 0 ;;
  *)    echo "[FAIL] Invalid choice: $choice" >&2; exit 2 ;;
esac
