#!/usr/bin/env bash
# utils.sh — colors, logging, and helpers

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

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
  local level="$1"
  local msg="$2"
  local log_file="${LOG_FILE:-$HOME/.ez_usb_transfer.log}"
  local timestamp
  timestamp=$(date '+%Y-%m-%d %H:%M:%S')
  local max_kb="${LOG_MAX_SIZE_KB:-5120}"
  if [ "$max_kb" -gt 0 ] && [ -f "$log_file" ]; then
    local size_kb
    size_kb=$(du -sk "$log_file" 2>/dev/null | cut -f1)
    if [ "${size_kb:-0}" -gt "$max_kb" ]; then
      mv "$log_file" "${log_file}.1" 2>/dev/null || true
    fi
  fi
  printf "%s [%s] %s\n" "$timestamp" "$level" "$msg" >> "$log_file" 2>/dev/null || true
}

human_size() {
  local path="$1"
  du -sh "$path" 2>/dev/null | cut -f1 || echo "?"
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

sha256_file() {
  local file="$1"
  if have_cmd sha256sum; then
    sha256sum "$file" | awk '{print $1}'
  elif have_cmd shasum; then
    shasum -a 256 "$file" | awk '{print $1}'
  elif have_cmd openssl; then
    openssl dgst -sha256 "$file" | awk '{print $NF}'
  elif have_cmd python3; then
    python3 - "$file" <<'PY2'
import hashlib,sys
h=hashlib.sha256()
with open(sys.argv[1],'rb') as f:
    for b in iter(lambda:f.read(1024*1024), b''):
        h.update(b)
print(h.hexdigest())
PY2
  else
    echo ""
    return 1
  fi
}

next_step() {
  printf "
  ${BOLD}Next step:${NC} %s
" "$1"
}
