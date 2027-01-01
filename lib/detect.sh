#!/usr/bin/env bash
# detect.sh — USB/storage detection (Termux + Android + VM edge cases)

# Detect USB/removable drives from /proc/mounts.
# Prints mount points, one per line.
detect_usb_drives() {
  local mounts=""
  # Primary Android USB OTG mount
  mounts=$(awk '($2 ~ "^/mnt/media_rw/[A-Za-z0-9_-]+$") && ($3 ~ /vfat|exfat|ntfs|fuseblk|sdfat/) {print $2}' /proc/mounts 2>/dev/null | sort -u)
  # Some devices expose under /storage/<UUID>
  if [ -z "$mounts" ]; then
    mounts=$(awk '($2 ~ "^/storage/[A-Za-z0-9_-]+$") && ($2 !~ /emulated|self/) && ($3 ~ /vfat|exfat|ntfs|fuseblk|sdfat/) {print $2}' /proc/mounts 2>/dev/null | sort -u)
  fi
  # Termux symlink (if present)
  if [ -d "$HOME/storage/external-1" ]; then
    local ext1
    ext1=$(readlink -f "$HOME/storage/external-1" 2>/dev/null || echo "$HOME/storage/external-1")
    if [ -n "$mounts" ]; then
      mounts=$(printf "%s\n%s\n" "$mounts" "$ext1")
    else
      mounts="$ext1"
    fi
  fi
  # De-dup
  printf "%s\n" "$mounts" | awk 'NF && !seen[$0]++'
}

detect_first_usb() {
  detect_usb_drives | head -n 1
}

get_fs_type() {
  local mount="$1"
  awk -v m="$mount" '$2==m {print $3; exit}' /proc/mounts 2>/dev/null || echo "unknown"
}

is_writable() {
  local path="$1"
  [ -d "$path" ] && [ -w "$path" ]
}

list_termux_dirs() {
  local dirs=("$HOME" "$HOME/storage" "$HOME/storage/shared" "$HOME/storage/downloads" "$HOME/projects")
  local d
  for d in "${dirs[@]}"; do
    if [ -d "$d" ]; then
      printf "%s\t%s\n" "$d" "$(du -sh "$d" 2>/dev/null | cut -f1)"
    fi
  done
}

# Detailed USB report (useful when interactive detection fails)
find_usb_report() {
  printf "  ${BOLD}USB/removable mounts (from /proc/mounts)${NC}\n\n"
  local found=0
  while read -r src tgt fstype opts _rest; do
    case "$fstype" in vfat|exfat|ntfs|ntfs3|fuseblk|sdfat) ;; *) continue ;; esac
    case "$tgt" in
      /mnt/media_rw/*|/storage/*|/media/*) ;;
      *) continue ;;
    esac
    found=1
    printf "  ${GREEN}MOUNT${NC}: %s\n" "$tgt"
    printf "    source: %s\n" "$src"
    printf "    type:   %s\n" "$fstype"
    printf "    opts:   %s\n" "$opts"
    if [ -d "$tgt" ]; then
      local r=yes w=no
      [ -r "$tgt" ] && r=yes || r=no
      [ -w "$tgt" ] && w=yes || w=no
      printf "    access: readable=%s writable=%s\n" "$r" "$w"
      local dfline
      dfline=$(df -h "$tgt" 2>/dev/null | awk 'NR==2 {print $2" total, "$3" used, "$4" free ("$5")"}')
      [ -n "$dfline" ] && printf "    space:  %s\n" "$dfline"
      printf "    top-level:\n"
      ls -la "$tgt" 2>&1 | head -n 8 | sed 's/^/      /'
    fi
    printf "\n"
  done < /proc/mounts

  printf "  ${BOLD}Candidate dirs${NC}\n"
  local cand
  for cand in /mnt/media_rw/* /storage/* "$HOME"/storage/external-*; do
    [ -e "$cand" ] || continue
    printf "  - %s\n" "$cand"
  done

  if [ "$found" -eq 0 ]; then
    printf "\n  ${YELLOW}No USB/removable filesystem mount found.${NC}\n"
    printf "  What this means: this environment cannot see a mounted USB drive.\n"
    printf "  What to try:\n"
    printf "    1. Plug in the USB drive and unlock your phone.\n"
    printf "    2. Android: look for /mnt/media_rw/<UUID> in /proc/mounts.\n"
    printf "    3. Termux: run termux-setup-storage and accept the permission prompt.\n"
    printf "    4. VM/proot (Droid terminal): USB is often NOT passed through.\n"
    printf "       Use /mnt/shared (shared storage) as a bridge, then copy to USB from Android.\n"
    printf "       See docs/DROID_VM_BRIDGE.md and docs/PIXEL_TERMINAL_ACCESS.md\n"
  else
    printf "  ${BOLD}Next step:${NC} use the mount path above as --dest (example: /mnt/media_rw/A6A0-C17C).\n"
  fi
}

# Environment health check
doctor_report() {
  header
  printf "\n  ${BOLD}Doctor / Health Check${NC}\n\n"

  printf "  ${BOLD}Tools:${NC}\n"
  local t
  for t in bash tar gzip sha256sum rsync python3 df du find awk split; do
    if command -v "$t" >/dev/null 2>&1; then
      printf "    ${GREEN}✓${NC} %-10s %s\n" "$t" "$(command -v "$t")"
    else
      printf "    ${YELLOW}!${NC} %-10s missing\n" "$t"
    fi
  done

  printf "\n  ${BOLD}Storage:${NC}\n"
  df -h "${HOME:-/}" /sdcard 2>/dev/null | awk 'NR==1 || NR>1 {print "    "$0}' || true
  local avail_kb
  avail_kb=$(df -Pk "${HOME:-/}" 2>/dev/null | awk 'NR==2 {print $4}')
  if [ -n "${avail_kb:-}" ] && [ "$avail_kb" -lt 1048576 ]; then
    printf "    ${YELLOW}!${NC} Low free space on home filesystem. Backups/copies may fail with 'No space left on device'.\n"
    printf "    ${DIM}Hint: clear temp/cache first: find "${TMPDIR:-/tmp}" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +${NC}\n"
  fi

  local usb
  usb="$(detect_first_usb || true)"
  printf "\n  ${BOLD}USB:${NC}\n"
  if [ -n "$usb" ]; then
    printf "    ${GREEN}✓${NC} detected: %s\n" "$usb"
    printf "    type: %s\n" "$(get_fs_type "$usb")"
    printf "    writable: %s\n" "$( [ -w "$usb" ] && echo yes || echo no )"
    if [ ! -w "$usb" ]; then
      printf "    ${YELLOW}!${NC} USB not writable from this shell. Try Shizuku/Shevery route or copy via Android file manager.\n"
    fi
  else
    printf "    ${YELLOW}!${NC} no USB mount detected\n"
    printf "    ${DIM}Hint: plug in drive, unlock phone, run --find-usb for details.${NC}\n"
    printf "    ${DIM}In a VM/proot, USB may need /mnt/shared bridge (docs/DROID_VM_BRIDGE.md).${NC}\n"
  fi

  printf "\n  ${BOLD}Shizuku/Shevery route:${NC}\n"
  if command -v rish >/dev/null 2>&1; then
    printf "    ${GREEN}✓${NC} rish found: %s\n" "$(command -v rish)"
  else
    printf "    ${DIM}- rish not found (ok if you don't use Shizuku shell)${NC}\n"
  fi
  printf "    ${DIM}See docs/SHIZUKU_SHEVERY_ROUTE.md for permission/access route.${NC}\n" 

  printf "\n  ${BOLD}Temp space:${NC}\n"
  if [ -n "${TMPDIR:-}" ]; then
    printf "    TMPDIR=%s\n" "$TMPDIR"
    du -sh "${TMPDIR}" 2>/dev/null | awk '{print "    TMPDIR size: "$1}' || true
  else
    printf "    TMPDIR not set (using /tmp)\n"
  fi

  printf "\n  ${BOLD}Hints:${NC}\n"
  printf "    - If phone is full: clear temp/cache before backup.\n"
  printf "    - For large backups use: --tar --split 4096m\n"
  printf "    - Always verify: sha256sum -c <backup>.sha256\n"
}
