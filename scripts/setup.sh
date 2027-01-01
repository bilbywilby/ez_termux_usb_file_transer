#!/usr/bin/env bash
# setup.sh — Termux dependency/permission setup for ez_usb_transfer
set -euo pipefail

echo "=== ez_termux_usb_file_transer setup ==="

if command -v pkg >/dev/null 2>&1; then
  echo "[1/3] Installing packages (termux)..."
  pkg update -y || true
  pkg install -y rsync tar gzip coreutils findutils python || true
else
  echo "[1/3] pkg not found (not Termux?). Ensure rsync/tar/gzip/python3 are installed."
fi

echo "[2/3] Checking storage access..."
if command -v termux-setup-storage >/dev/null 2>&1; then
  if [ ! -d "$HOME/storage" ]; then
    echo "Running termux-setup-storage (grant permission on Android prompt)..."
    termux-setup-storage || true
  else
    echo "Termux storage already configured."
  fi
else
  echo "termux-setup-storage not available; skipping."
fi

echo "[3/3] Making scripts executable..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
chmod +x "$SCRIPT_DIR/ez_usb_transfer.sh" "$SCRIPT_DIR"/scripts/*.sh || true

echo
echo "Setup complete. Run:"
echo "  ./ez_usb_transfer.sh --find-usb"
echo "  ./ez_usb_transfer.sh"
