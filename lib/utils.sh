#!/usr/bin/env bash
# utils.sh — colors, logging, and helpers

RED='\033[0;31m'
GREEN='0;32m'
YELLOW='1;33m'
BLUE='0;34m'
CYAN='0;36m'
BOLD='1m'
DIM='2m'
NC='0m'

ILLEGAL_CHARS=(":" "*" "?" "<" ">" "|")

clear_screen() { clear 2>/dev/null || printf '\033[2J\033[H'; }

header() {
  clear_screen
  printf "${BOLD}${CYAN}"
  cat <<'EOF'
  ╔══════════════════════════════════════════════════════════╗
  ║        EZ TERMUX / ANDROID → USB FLASH DRIVE BACKUP     ║
  ╚══════════════════════════════════════════════════════════╝
EOF
  printf "${NC}"
}

info()    { printf "  ${BLUE}ℹ${NC} %s\n" "$1"; }
success() { printf "  ${GREEN}✓${NC} %s\n" "$1"; }
warn()    { printf "  ${YELLOW}⚠${NC} %s\n" "$1"; }
error()   { printf "  ${RED}✗${NC} %s\n" "$1"; }
pause() {
  if [ -t 0 ]; then
    printf "\n  ${DIM}Press Enter to continue...${NC}"
    read -r || true
  fi
}

log() {
  # log LEVEL MESSAGE
  local level="${1:-INFO}"
  shift || true
  local msg="$*"
  local ts logfile
  ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf '')"
  logfile="${LOG_FILE:-$HOME/.ez_usb_transfer.log}"
  printf '%s [%s] %s\n' "$ts" "$level" "$msg" >> "$logfile" 2>/dev/null || true
}

next_step() {
  # Show a suggested next action (non-fatal helper)
  local msg="$*"
  [ -n "$msg" ] || return 0
  printf "  ${DIM}Next:${NC} %s\n" "$msg"
}
# Filename sanitizer for exFAT/FAT32/Windows compatibility
sanitize_filename() {
  local filename="$1"
  # Replace illegal characters : * ? " < > | with underscore using sed
  local result
  result=$(printf '%s' "$filename" | sed 's/[?*?"<>\|:]/_/g')
  # Remove leading/trailing spaces and dots (repeat until stable)
  until [ "$result" = "${result# }" ] && [ "$result" = "${result% }" ] && \
        [ "$result" = "${result%.}" ] && [ "$result" = "${result%. }" ]; do
    result="${result# }"
    result="${result% }"
    result="${result%.}"
    result="${result%. }"
  done
  # Remove leading dots (repeat until stable)
  until [ "$result" = "${result%.}" ]; do
    result="${result%.}"
  done
  # Collapse multiple underscores
  while [[ "$result" == *'__'* ]]; do
    result="${result//__/_}"
  done
  # Ensure not empty
  if [ -z "$result" ]; then result="_unnamed_"; fi
  printf '%s' "$result"
}

# ============================================================
# Overhead Calculator for Compression & Archives
# ============================================================
overhead_calculate() {
  local source_size="$1"
  local overhead_5=$(( source_size * 5 / 100 ))
  local overhead_10=$(( source_size * 10 / 100 ))
  local overhead_15=$(( source_size * 15 / 100 ))
  printf "Source size: %s MB\n" $(( source_size / 1048576 ))
  printf "5%% overhead (minimum): %s MB\n" $overhead_5
  printf "10%% overhead (recommended): %s MB\n" $overhead_10
  printf "15%% overhead (maximum safety): %s MB\n" $overhead_15
  printf "Recommended split size (10%%): %s MB\n" $overhead_10
}
