#!/usr/bin/env bash
#
# ez_usb_transfer.sh — EZ Termux / Android → USB Flash Drive Transfer Tool
# Version: 1.2.0
#
# Works in Termux and similar Android Linux environments.
# Handles real-world cases: exFAT USB mounts, /mnt/media_rw, VM/proot namespace gaps.
#
# Usage:
#   ./ez_usb_transfer.sh                                      # Interactive menu
#   ./ez_usb_transfer.sh --scan                               # Scan locations
#   ./ez_usb_transfer.sh --find-usb                           # USB mount diagnostics
#   ./ez_usb_transfer.sh --doctor                             # Environment health check
#   ./ez_usb_transfer.sh --verify <file.sha256>               # Verify checksums
#   ./ez_usb_transfer.sh --src <dir> --dest <path|auto>       # Copy
#   ./ez_usb_transfer.sh --src <dir> --dest auto --tar --split 4096m --dry-run

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$SCRIPT_DIR/lib"
CONFIG_FILE="$SCRIPT_DIR/config/transfer.conf"

if [ -f "$CONFIG_FILE" ]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

# shellcheck disable=SC1091
source "$LIB_DIR/utils.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/detect.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/manifest.sh"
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
DRY_RUN=false
YES_FLAG=false
VERIFY_FILE=""
RESTORE_FILE=""
RESTORE_TO=""
BRIDGE_DEST=""
SPLIT_SIZE="${SPLIT_SIZE:-}"

show_help() {
  cat <<EOF
${BOLD:-}ez_usb_transfer.sh${NC:-} — Termux / Android → USB Flash Drive Transfer Tool (v1.2.0)

${BOLD:-}Quick start:${NC:-}
  ./ez_usb_transfer.sh --find-usb              # 1) find your USB mount
  ./ez_usb_transfer.sh --doctor                # 2) check space/tools
  ./ez_usb_transfer.sh --src "\$HOME/projects" --dest auto --tar --split 4096m  # 3) backup

${BOLD:-}Usage:${NC:-}
  ./ez_usb_transfer.sh [OPTIONS]

${BOLD:-}Options:${NC:-}
  (no args)                  Interactive menu (guided)
  --scan                     Scan and display storage/USB locations
  --find-usb                 Print USB/removable mount diagnostics (from /proc/mounts)
  --doctor                   Check environment (space, tools, writable USB)
  --verify <file.sha256>     Verify checksums from a .sha256 file
  --src <dir>                Source directory
  --dest <path|auto>         Destination path, or 'auto' to detect first USB mount
  --tar                      Backup as a .tar.gz archive (recommended for large backups)
  --split <size>             Split archive parts (e.g. 4096m). Implies --tar
  --dry-run                  Show plan only; do not copy/write
  --yes                      Skip "Proceed?" prompt (non-interactive safe mode; --delete still confirms)
  --restore <archive>        Restore a .tar.gz or split .tar.gz.part-* set
  --to <dir>                 Destination directory for --restore
  --bridge <dir>             Copy a backup file to a shared bridge dir (e.g. /mnt/shared/Download)
  --delete                   Delete source after successful verified copy (DANGEROUS)
  -h, --help                 Show this help

${BOLD:-}Examples:${NC:-}
  ./ez_usb_transfer.sh --find-usb
  ./ez_usb_transfer.sh --doctor
  ./ez_usb_transfer.sh --src "\$HOME/projects" --dest auto
  ./ez_usb_transfer.sh --src "\$HOME" --dest /mnt/media_rw/A6A0-C17C --tar --split 4096m
  ./ez_usb_transfer.sh --verify /mnt/media_rw/A6A0-C17C/home-backup-2026-12-31.tar.gz.sha256

${BOLD:-}Hints:${NC:-}
  - USB on Android is often: /mnt/media_rw/<UUID>  (example: /mnt/media_rw/A6A0-C17C)
  - exFAT may reject permission metadata; tar.gz keeps perms/symlinks inside the archive.
  - For big backups, prefer --tar --split 4096m.
  - In a VM/proot with no USB: use /mnt/shared bridge (docs/DROID_VM_BRIDGE.md).
EOF
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --scan) MODE="scan"; shift ;;
      --find-usb) MODE="find-usb"; shift ;;
      --doctor) MODE="doctor"; shift ;;
      --wizard) MODE="wizard"; shift ;;
      --verify) MODE="verify"; VERIFY_FILE="${2:-}"; shift 2 ;;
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
      --dry-run) DRY_RUN=true; shift ;;
      --yes) YES_FLAG=true; shift ;;
      --restore) MODE="restore"; RESTORE_FILE="${2:-}"; shift 2 ;;
      --to) RESTORE_TO="${2:-}"; shift 2 ;;
      --bridge) MODE="bridge"; BRIDGE_DEST="${2:-}"; shift 2 ;;
      -h|--help) show_help; exit 0 ;;
      *) error "Unknown option: $1"; show_help; exit 1 ;;
    esac
  done
}

preflight_check() {
  if command -v termux-setup-storage >/dev/null 2>&1; then
    if [ ! -d "$HOME/storage" ]; then
      clear_screen
      printf "\n  ${BOLD}${CYAN}EZ USB Transfer Setup${NC}\n\n"
      warn "Termux storage not configured ($HOME/storage missing)."
      printf "  Hint: grant storage permission when Android prompts you.\n\n"
      termux-setup-storage || true
      printf "\n  ${GREEN}Done.${NC}\n"
      pause
    fi
  fi
}

status_line() {
  local usb
  usb="$(detect_first_usb || true)"
  if [ -n "$usb" ]; then
    local free
    free=$(df -h "$usb" 2>/dev/null | awk 'NR==2 {print $4" free"}')
    printf "  ${DIM}USB detected:${NC} ${GREEN}%s${NC} ${DIM}(%s)${NC}\n" "$usb" "${free:-?}"
  else
    printf "  ${DIM}USB detected:${NC} ${YELLOW}none${NC} ${DIM}(plug in OTG drive, then option 2)${NC}\n"
  fi
  if [ -n "$SOURCE" ]; then printf "  ${DIM}Source:${NC} %s\n" "$SOURCE"; else printf "  ${DIM}Source:${NC} (not set)  ${DIM}hint: pick the folder you want to back up${NC}\n"; fi
  if [ -n "$DEST" ]; then printf "  ${DIM}Dest:${NC}   %s\n" "$DEST"; else printf "  ${DIM}Dest:${NC}   (not set)  ${DIM}hint: auto-detects USB${NC}\n"; fi
}

menu_main() {
  header
  printf "\n  ${BOLD}Main Menu${NC} ${DIM}(choose a number, Enter to confirm)${NC}\n"
  printf "  ┌──────────────────────────────────────────────────────────────┐\n"
  printf "  │ ${CYAN}1${NC}  Scan locations             ${DIM}(show Termux + USB paths)${NC}     │\n"
  printf "  │ ${CYAN}2${NC}  Find USB (detailed)       ${DIM}(recommended first step)${NC}      │\n"
  printf "  │ ${CYAN}3${NC}  Doctor / health check     ${DIM}(space, tools, permissions)${NC}   │\n"
  printf "  │ ${CYAN}4${NC}  Select source             ${DIM}(what to back up)${NC}            │\n"
  printf "  │ ${CYAN}5${NC}  Select destination        ${DIM}(USB mount)${NC}                  │\n"
  printf "  │ ${CYAN}6${NC}  Copy folder               ${DIM}(small/medium; exFAT-safe)${NC}   │\n"
  printf "  │ ${CYAN}7${NC}  Backup as tar.gz          ${DIM}(recommended for large/full)${NC}  │\n"
  printf "  │ ${CYAN}8${NC}  Verify .sha256 file       ${DIM}(confirm backup integrity)${NC}    │\n"
  printf "  │ ${CYAN}9${NC}  Run full-system backup wizard${NC}          │\n"
  printf "  │ ${CYAN}0${NC}  Quit                                                    │\n"
  printf "  └──────────────────────────────────────────────────────────────┘\n\n"
  status_line
  printf "\n  ${BOLD}>${NC} "
  read -r choice
  case "$choice" in
    1) scan_all ;;
    2) find_usb_report; pause ;;
    3) doctor_report; pause ;;
    4) select_source ;;
    5) select_destination ;;
    6) menu_transfer false false ;;
    7) menu_transfer_tar ;;
    8) menu_verify ;;
    9) wizard_full_backup ;;
    10) view_log ;;
    0) printf "\n  ${GREEN}Bye.${NC}\n"; log "INFO" "Session ended."; exit 0 ;;
    *) warn "Invalid option. Hint: enter a number from the menu (e.g. 2)."; pause ;;
  esac
}

require_source_dest() {
  if [ -z "${SOURCE:-}" ]; then
    header
    warn "No source selected yet."
    printf "  ${DIM}Hint: choose the folder to back up (example: %s)${NC}\n" "$HOME/projects"
    select_source
  fi
  if [ -z "${DEST:-}" ]; then
    header
    warn "No destination selected yet."
    printf "  ${DIM}Hint: plug in USB and pick its mount (example: /mnt/media_rw/A6A0-C17C)${NC}\n"
    select_destination
  fi
}

menu_transfer() {
  local delete_flag="$1"
  local tar_flag="$2"
  require_source_dest
  [ -z "$SOURCE" ] || [ -z "$DEST" ] && return
  perform_transfer "$SOURCE" "$DEST" "$delete_flag" "$tar_flag" "$SPLIT_SIZE" "$DRY_RUN" "$YES_FLAG"
}

menu_transfer_tar() {
  require_source_dest
  [ -z "$SOURCE" ] || [ -z "$DEST" ] && return
  printf "\n  ${DIM}Hint: for large backups use 4096 (MB) to split into 4G parts.${NC}\n"
  printf "  ${BOLD}>${NC} Split size in MB (Enter = single archive): "
  read -r split_mb
  if [ -n "$split_mb" ]; then
    SPLIT_SIZE="${split_mb}m"
  else
    SPLIT_SIZE=""
  fi
  printf "  ${BOLD}>${NC} Dry run first? (y/N): "
  read -r dr
  if [ "$dr" = "y" ] || [ "$dr" = "Y" ]; then DRY_RUN=true; else DRY_RUN=false; fi
  perform_transfer "$SOURCE" "$DEST" false true "$SPLIT_SIZE" "$DRY_RUN" "$YES_FLAG"
}

menu_verify() {
  header
  printf "\n  ${BOLD}Verify checksums${NC}\n"
  printf "  ${DIM}Hint: paste the path to a .sha256 file on the USB (e.g. /mnt/media_rw/<UUID>/home-backup-YYYY-MM-DD.tar.gz.sha256)${NC}\n\n"
  printf "  ${BOLD}>${NC} .sha256 file path: "
  read -r vf
  if [ -z "$vf" ]; then warn "No file provided."; pause; return; fi
  verify_sha256_file "$vf"
  pause
}

view_log() {
  header
  printf "\n  ${BOLD}Transfer Log${NC} ${DIM}(%s)${NC}\n\n" "$LOG_FILE"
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
  printf "  ${DIM}What do you want to back up? Enter a folder path.${NC}\n"
  printf "  ${DIM}Examples: \$HOME/projects   \$HOME   /sdcard${NC}\n"
  printf "  ${DIM}Default: %s${NC}\n\n" "$DEFAULT_SOURCE"
  printf "  ${BOLD}>${NC} Source path: "
  read -r choice
  if [ -z "$choice" ]; then choice="$DEFAULT_SOURCE"; fi
  if [ -d "$choice" ]; then
    SOURCE="$choice"
    local sz
    sz=$(du -sh "$SOURCE" 2>/dev/null | cut -f1)
    success "Source: ${BOLD}$SOURCE${NC} ${DIM}(${sz:-unknown size})${NC}"
  else
    error "Not a directory: $choice"
    printf "  ${DIM}Hint: use an absolute path, or check spelling.${NC}\n"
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
    printf "\n  ${YELLOW}Hints:${NC}\n"
    printf "  1. Plug in USB OTG drive and unlock the phone\n"
    printf "  2. Run option 2 (Find USB) or: grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts\n"
    printf "  3. Android mount is often /mnt/media_rw/<UUID> (example: /mnt/media_rw/A6A0-C17C)\n"
    printf "  4. In proot/VM, USB may not be visible — use /mnt/shared bridge (docs/DROID_VM_BRIDGE.md)\n"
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
  printf "\n  ${DIM}Tip: press Enter to use [1] (recommended when only one USB is connected).${NC}\n"
  printf "  ${BOLD}>${NC} Enter number (or full path): "
  read -r choice
  if [ -z "$choice" ] && [ "${#drive_list[@]}" -ge 1 ]; then choice=1; fi
  if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#drive_list[@]}" ]; then
    DEST="${drive_list[$((choice-1))]}"
    success "Destination: ${BOLD}$DEST${NC}"
  elif [ -d "$choice" ]; then
    DEST="$choice"
    success "Destination: ${BOLD}$DEST${NC}"
  else
    error "Invalid selection."
    printf "  ${DIM}Hint: enter the number shown, or paste the mount path.${NC}\n"
  fi
  pause
}

scan_all() {
  header
  printf "\n  ${BOLD}─── STORAGE / USB LOCATIONS ───${NC}\n\n"
  find_usb_report
  printf "\n  ${BOLD}─── COMMON SOURCE LOCATIONS ───${NC}\n\n"
  list_termux_dirs | while IFS=$'\t' read -r path size; do
    [ -z "$path" ] && continue
    printf "  %-55s ${CYAN}%s${NC}\n" "$path" "$size"
  done
  printf "\n  ${DIM}Hint: if USB is missing in a VM/proot, see docs/DROID_VM_BRIDGE.md${NC}\n"
  pause
}

run_non_interactive() {
  if [ -z "$DEST" ]; then DEST="$(detect_first_usb || true)"; fi
  if [ -z "$DEST" ]; then
    log "ERROR" "No USB drive found"
    echo "No USB drive detected." >&2
    echo "What to do:" >&2
    echo "  1) Plug in the USB drive and unlock the phone" >&2
    echo "  2) Run: bash ./ez_usb_transfer.sh --find-usb" >&2
    echo "  3) If you're in a VM/proot and USB never appears, use /mnt/shared bridge (docs/DROID_VM_BRIDGE.md)" >&2
    exit 1
  fi
  if [ -z "$SOURCE" ] || [ ! -d "$SOURCE" ]; then
    echo "Source not found: ${SOURCE:-<empty>}" >&2
    echo "Hint: pass an existing folder, e.g. --src "$HOME/projects"" >&2
    exit 1
  fi
  perform_transfer "$SOURCE" "$DEST" "$DELETE_FLAG" "$TAR_FLAG" "$SPLIT_SIZE" "$DRY_RUN" "$YES_FLAG"
}

wizard_full_backup() {
  clear
  header
  echo ""
  echo "========================================="
  echo "  Full-System Backup Wizard"
  echo "========================================="
  echo ""
  echo "This wizard will guide you through a complete"
  echo "backup of your most important files to USB."
  echo ""
  echo "Step 1: Detect USB drive"
  echo "  Running: bash ./scripts/find_usb.sh"
  echo ""
  read -r -p "Press Enter to continue or 'q' to quit: " cont
  if [ "$cont" = "q" ]; then
    echo "Aborted."
    pause
    return
  fi
  bash ./scripts/find_usb.sh
  echo ""
  echo "Step 2: Check health and space"
  echo "  Running: bash ./ez_usb_transfer.sh --doctor"
  echo ""
  read -r -p "Press Enter to continue or 'q' to quit: " cont
  if [ "$cont" = "q" ]; then
    echo "Aborted."
    pause
    return
  fi
  bash ./ez_usb_transfer.sh --doctor
  echo ""
  echo "Step 3: Select source directory"
  echo "  Default: $HOME (your home directory)"
  echo "  Or enter a specific directory path:"
  read -r -p "Source [$HOME]: " source_choice
  if [ -z "$source_choice" ]; then
    source_choice="$HOME"
  fi
  if [ ! -d "$source_choice" ]; then
    echo "Error: '$source_choice' is not a directory."
    pause
    return
  fi
  echo ""
  echo "Step 4: Select backup mode"
  echo "  1) Tar.gz archive (recommended, split into 4G parts)"
  echo "  2) Folder copy (faster for small dirs, exFAT-friendly)"
  read -r -p "Backup mode [1]: " mode_choice
  if [ -z "$mode_choice" ] || [ "$mode_choice" = "1" ]; then
    backup_mode="tar"
    split_size="4096m"
  else
    backup_mode="copy"
    split_size=""
  fi
  echo ""
  echo "Step 5: Confirm backup plan"
  echo "  Source: $source_choice"
  echo "  Backup mode: $backup_mode"
  if [ "$backup_mode" = "tar" ]; then
    echo "  Split size: $split_size"
  fi
  echo "  Destination will be auto-detected USB drive"
  read -r -p "Proceed with this plan? (y/N): " confirm
  if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
    echo "Aborted."
    pause
    return
  fi
  echo ""
  echo "Starting backup..."
  if [ "$backup_mode" = "tar" ]; then
    bash ./ez_usb_transfer.sh --src "$source_choice" --dest auto --tar --split "$split_size"
  else
    bash ./ez_usb_transfer.sh --src "$source_choice" --dest auto
  fi
  echo ""
  echo "Backup complete!"
  echo "  Verify with: bash ./ez_usb_transfer.sh --verify <file>.sha256"
  echo ""
  next_step "Check the backup is accessible on the USB drive."
  pause
}
main() {
  parse_args "$@"
  case "$MODE" in
    scan) scan_all ;;
    find-usb) find_usb_report ;;
    doctor) doctor_report ;;
    verify) verify_sha256_file "$VERIFY_FILE" ;;
    restore) restore_backup "$RESTORE_FILE" "$RESTORE_TO" "$DRY_RUN" "$YES_FLAG" ;;
    bridge) bridge_copy "$SOURCE" "$BRIDGE_DEST" "$YES_FLAG" ;;
    non-interactive) run_non_interactive ;;
    interactive) preflight_check; while true; do menu_main; done ;;
  esac
}

main "$@"
