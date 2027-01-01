#!/usr/bin/env bash
#
# ez_usb_transfer.sh — EZ Termux / Android → USB Flash Drive Transfer Tool
# Version: 1.1.0
#
# Works in Termux and similar Android Linux environments.
# Handles real-world cases: exFAT USB mounts, /mnt/media_rw, VM/proot namespace gaps.
#
# Usage:
#   ./ez_usb_transfer.sh                                      # Interactive mode
#   ./ez_usb_transfer.sh --scan                               # Scan only
#   ./ez_usb_transfer.sh --find-usb                           # Show USB mount + diagnostics
#   ./ez_usb_transfer.sh --src <dir> --dest <path|auto>       # Non-interactive copy
#   ./ez_usb_transfer.sh --src <dir> --dest auto --tar       # Backup as tar.gz
#   ./ez_usb_transfer.sh --src <dir> --dest auto --tar --split 4096m
#   ./ez_usb_transfer.sh --src <dir> --dest auto --delete    # Copy then delete source

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$SCRIPT_DIR/lib"
CONFIG_FILE="$SCRIPT_DIR/config/transfer.conf"

# Load config (optional)
if [ -f "$CONFIG_FILE" ]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

# Load libraries
# shellcheck disable=SC1091
source "$LIB_DIR/utils.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/detect.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/transfer.sh"

# Defaults
DEFAULT_SOURCE="${DEFAULT_SOURCE:-$HOME}"
DEFAULT_DEST="${DEFAULT_DEST:-}"
LOG_FILE="${LOG_FILE:-$HOME/.ez_usb_transfer.log}"
LOG_MAX_SIZE_KB="${LOG_MAX_SIZE_KB:-5120}"

# State
SOURCE=""
DEST=""
MODE="interactive"
DELETE_FLAG=false
TAR_FLAG=false
SPLIT_SIZE="${SPLIT_SIZE:-}"

show_help() {
  cat <<EOF
${BOLD:-}ez_usb_transfer.sh${NC:-} — Termux / Android → USB Flash Drive Transfer Tool

${BOLD:-}Usage:${NC:-}
  ./ez_usb_transfer.sh [OPTIONS]

${BOLD:-}Options:${NC:-}
  (no args)                  Interactive menu
  --scan                     Scan and display storage/USB locations
  --find-usb                 Print USB/removable mount diagnostics (from /proc/mounts)
  --src <dir>                Source directory
  --dest <path|auto>         Destination path, or 'auto' to detect first USB mount
  --tar                      Backup as a .tar.gz archive (preserves perms/symlinks/names)
  --split <size>             Split tar.gz into parts (e.g. 4096m). Implies --tar
  --delete                   Delete source after successful verified copy (DANGEROUS)
  -h, --help                 Show this help

${BOLD:-}Examples:${NC:-}
  ./ez_usb_transfer.sh --scan
  ./ez_usb_transfer.sh --find-usb
  ./ez_usb_transfer.sh --src "$HOME/projects" --dest auto
  ./ez_usb_transfer.sh --src "$HOME" --dest /mnt/media_rw/A6A0-C17C --tar --split 4096m
  ./ez_usb_transfer.sh --src "$HOME/mydir" --dest auto --delete

${BOLD:-}Notes:${NC:-}
  - On Android, USB is often mounted at /mnt/media_rw/<UUID> (exFAT/vfat/ntfs).
  - exFAT may reject permission metadata copies (cp -a); this tool falls back safely.
  - For large backups, prefer --tar (optionally --split) over plain folder copy.
EOF
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --scan) MODE="scan"; shift ;;
      --find-usb) MODE="find-usb"; shift ;;
      --src) MODE="non-interactive"; SOURCE="${2:-}"; shift 2 ;;
      --dest)
        DEST="${2:-}"
        if [ "$DEST" = "auto" ]; then
          DEST="$(detect_first_usb || true)"
        fi
        shift 2
        ;;
      --delete) DELETE_FLAG=true; shift ;;
      --tar) TAR_FLAG=true; shift ;;
      --split) TAR_FLAG=true; SPLIT_SIZE="${2:-}"; shift 2 ;;
      -h|--help) show_help; exit 0 ;;
      *) error "Unknown option: $1"; show_help; exit 1 ;;
    esac
  done
}

preflight_check() {
  # Termux convenience: request storage access if Termux layout exists
  if command -v termux-setup-storage >/dev/null 2>&1; then
    if [ ! -d "$HOME/storage" ]; then
      clear_screen
      printf "\n  ${BOLD}${CYAN}EZ USB Transfer Setup${NC}\n\n"
      warn "Termux storage not configured ($HOME/storage missing)."
      printf "  Running 'termux-setup-storage'...\n\n"
      termux-setup-storage || true
      printf "\n  ${GREEN}Done.${NC}\n"
      pause
    fi
  fi
}

menu_main() {
  header
  printf "\n  ${BOLD}Main Menu${NC}\n"
  printf "  ┌──────────────────────────────────────────────────────────┐\n"
  printf "  │ ${CYAN}1${NC}  Scan & display all locations                        │\n"
  printf "  │ ${CYAN}2${NC}  Find USB mount (detailed /proc/mounts diagnostics)   │\n"
  printf "  │ ${CYAN}3${NC}  Select source (directory)                            │\n"
  printf "  │ ${CYAN}4${NC}  Select destination (USB drive)                       │\n"
  printf "  │ ${CYAN}5${NC}  Transfer (copy source → destination)                 │\n"
  printf "  │ ${CYAN}6${NC}  Backup as tar.gz (recommended for large/full backup) │\n"
  printf "  │ ${CYAN}7${NC}  Transfer + delete source (DANGEROUS)                 │\n"
  printf "  │ ${CYAN}8${NC}  Stage to internal storage (fallback)                 │\n"
  printf "  │ ${CYAN}9${NC}  View transfer log                                    │\n"
  printf "  │ ${CYAN}0${NC}  Quit                                                 │\n"
  printf "  └──────────────────────────────────────────────────────────┘\n\n"
  [ -n "$SOURCE" ] && printf "  ${DIM}Source: %s${NC}\n" "$SOURCE"
  [ -n "$DEST" ] && printf "  ${DIM}Dest:   %s${NC}\n" "$DEST"
  printf "\n  ${BOLD}>${NC} "
  read -r choice
  case "$choice" in
    1) scan_all ;;
    2) find_usb_report; pause ;;
    3) select_source ;;
    4) select_destination ;;
    5) menu_transfer false false ;;
    6) menu_transfer_tar ;;
    7) menu_transfer true false ;;
    8) stage_fallback ;;
    9) view_log ;;
    0) printf "\n  ${GREEN}Bye.${NC}\n"; log "INFO" "Session ended."; exit 0 ;;
    *) warn "Invalid option."; pause ;;
  esac
}

require_source_dest() {
  if [ -z "${SOURCE:-}" ]; then
    header
    warn "No source selected."
    select_source
  fi
  if [ -z "${DEST:-}" ]; then
    header
    warn "No destination selected."
    select_destination
  fi
}

menu_transfer() {
  local delete_flag="$1"
  local tar_flag="$2"
  require_source_dest
  [ -z "$SOURCE" ] || [ -z "$DEST" ] && return
  perform_transfer "$SOURCE" "$DEST" "$delete_flag" "$tar_flag" "$SPLIT_SIZE"
}

menu_transfer_tar() {
  require_source_dest
  [ -z "$SOURCE" ] || [ -z "$DEST" ] && return
  printf "\n  ${BOLD}>${NC} Split size in MB (blank = single archive, recommended 4096 for big backups): "
  read -r split_mb
  if [ -n "$split_mb" ]; then
    SPLIT_SIZE="${split_mb}m"
  else
    SPLIT_SIZE=""
  fi
  perform_transfer "$SOURCE" "$DEST" false true "$SPLIT_SIZE"
}

view_log() {
  header
  printf "\n  ${BOLD}Transfer Log${NC}\n\n"
  if [ -f "$LOG_FILE" ]; then
    tail -80 "$LOG_FILE" | sed "s/^/  /"
  else
    info "No log file yet. Transfers will be logged to: $LOG_FILE"
  fi
  pause
}

select_source() {
  header
  printf "\n  ${BOLD}Select Source Directory${NC}\n\n"
  printf "  ${DIM}Enter a directory path (default: %s)${NC}\n\n" "$DEFAULT_SOURCE"
  printf "  ${BOLD}>${NC} "
  read -r choice
  if [ -z "$choice" ]; then
    choice="$DEFAULT_SOURCE"
  fi
  if [ -d "$choice" ]; then
    SOURCE="$choice"
    success "Source: ${BOLD}$SOURCE${NC}"
  else
    error "Not a directory: $choice"
  fi
  pause
}

select_destination() {
  header
  printf "\n  ${BOLD}Select Destination (USB Drive)${NC}\n\n"
  local usb_drives
  usb_drives=$(detect_usb_drives)
  if [ -z "$usb_drives" ]; then
    error "No USB drives detected."
    printf "\n  ${YELLOW}Tips:${NC}\n"
    printf "  • Plug in USB OTG drive and unlock the phone\n"
    printf "  • Check: grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts\n"
    printf "  • Android mount is often /mnt/media_rw/<UUID>\n"
    printf "  • In proot/VM, USB may not be visible (see docs/DROID_VM_BRIDGE.md)\n"
    pause
    return
  fi
  local i=1
  local -a drive_list=()
  while IFS= read -r drive; do
    [ -z "$drive" ] && continue
    local fs_type free
    fs_type=$(get_fs_type "$drive")
    free=$(df -h "$drive" 2>/dev/null | awk 'NR==2 {print $4" free of "$2}')
    printf "  ${GREEN}[%d]${NC} ${BOLD}%s${NC}  ${DIM}(%s, %s)${NC}\n" "$i" "$drive" "$fs_type" "$free"
    drive_list+=("$drive")
    i=$((i+1))
  done <<< "$usb_drives"
  printf "\n  ${BOLD}>${NC} Enter number (or full path): "
  read -r choice
  if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#drive_list[@]}" ]; then
    DEST="${drive_list[$((choice-1))]}"
    success "Destination: ${BOLD}$DEST${NC}"
  elif [ -d "$choice" ]; then
    DEST="$choice"
    success "Destination: ${BOLD}$DEST${NC}"
  else
    error "Invalid selection."
  fi
  pause
}

scan_all() {
  header
  printf "\n  ${BOLD}─── STORAGE / USB LOCATIONS ───${NC}\n\n"
  find_usb_report
  printf "\n  ${BOLD}─── TERMUX/USER LOCATIONS ───${NC}\n\n"
  list_termux_dirs | while IFS=$'\t' read -r path size; do
    [ -z "$path" ] && continue
    printf "  %-55s ${CYAN}%s${NC}\n" "$path" "$size"
  done
  pause
}

stage_fallback() {
  require_source_dest
  [ -z "$SOURCE" ] && return
  local stage="${STAGE_DIR:-$HOME/storage/downloads/usb_transfer}"
  mkdir -p "$stage"
  info "Staging copy to: $stage"
  cp -r -- "$SOURCE" "$stage/"
  success "Staged at: $stage/$(basename "$SOURCE")"
  log "INFO" "Staged $SOURCE -> $stage"
  printf "\n  ${YELLOW}Next:${NC} open Files app and move staged folder to USB, then verify before deleting source.\n"
  pause
}

run_non_interactive() {
  if [ -z "$DEST" ]; then
    DEST="$(detect_first_usb || true)"
  fi
  if [ -z "$DEST" ]; then
    log "ERROR" "No USB drive found"
    echo "No USB drive detected. Plug one in and re-run, or pass --dest /path." >&2
    exit 1
  fi
  if [ -z "$SOURCE" ] || [ ! -d "$SOURCE" ]; then
    echo "Source not found: ${SOURCE:-<empty>}" >&2
    exit 1
  fi
  perform_transfer "$SOURCE" "$DEST" "$DELETE_FLAG" "$TAR_FLAG" "$SPLIT_SIZE"
}

main() {
  parse_args "$@"
  case "$MODE" in
    scan) scan_all ;;
    find-usb) find_usb_report ;;
    non-interactive) run_non_interactive ;;
    interactive) preflight_check; while true; do menu_main; done ;;
  esac
}

main "$@"
