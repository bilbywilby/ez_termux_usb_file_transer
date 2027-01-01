#!/usr/bin/env bash
# cleanup.sh — remove staged transfer leftovers (safe, explicit)
set -euo pipefail

STAGE_DIR="${STAGE_DIR:-$HOME/storage/downloads/usb_transfer}"
LOG_FILE="${LOG_FILE:-$HOME/.ez_usb_transfer.log}"

echo "Stage dir: $STAGE_DIR"
echo "Log file:  $LOG_FILE"
echo
echo "This will delete staged files in: $STAGE_DIR"
printf "Type CLEAN to confirm: "
read -r confirm
if [ "$confirm" != "CLEAN" ]; then
  echo "Aborted."
  exit 1
fi

rm -rf -- "$STAGE_DIR"
echo "Removed $STAGE_DIR"

printf "Also remove log file? (y/N): "
read -r confirm2
if [ "$confirm2" = "y" ] || [ "$confirm2" = "Y" ]; then
  rm -f -- "$LOG_FILE" "${LOG_FILE}.1"
  echo "Removed logs."
fi
