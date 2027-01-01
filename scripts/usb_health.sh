#!/usr/bin/env bash
# usb_health.sh — Quick health check for USB/removable storage on Android/Termux/proot
set -euo pipefail

echo "=== USB/Storage Health Check ==="
echo

# 1. Detect mounts
echo "--- Mounted USB/removable drives ---"
found=0
while read -r src tgt fstype opts _rest; do
  case "$fstype" in vfat|exfat|ntfs|ntfs3|fuseblk|sdfat) ;; *) continue ;; esac
  case "$tgt" in /mnt/media_rw/*|/storage/*|/media/*) ;; *) continue ;; esac
  found=1
  echo "  $tgt"
  echo "    type: $fstype"
  echo "    opts: $opts"
  if [ -d "$tgt" ]; then
    echo "    writable: $([ -w "$tgt" ] && echo yes || echo no)"
    df -h "$tgt" 2>/dev/null | awk 'NR==2 {print "    space: "$2" total, "$3" used, "$4" free ("$5")"}'
  fi
  echo
done < /proc/mounts

if [ "$found" -eq 0 ]; then
  echo "No USB/removable mount found in /proc/mounts."
  echo "  • Is the drive plugged in and unlocked?"
  echo "  • On Android, try: termux-setup-storage"
  echo "  • In VM/proot, check /mnt/shared (virtiofs bridge)."
fi

# 2. Termux storage check
echo "--- Termux storage ---"
if [ -d "$HOME/storage" ]; then
  echo "  ~/storage exists."
  echo "  ~/storage/shared: $([ -d "$HOME/storage/shared" ] && echo yes || echo no)"
  echo "  ~/storage/external-1: $([ -d "$HOME/storage/external-1" ] && echo yes || echo no)"
else
  echo "  ~/storage missing. Run: termux-setup-storage"
fi

# 3. Free space on home
echo "--- Home filesystem ---"
avail_kb=$(df -Pk "${HOME:-/}" 2>/dev/null | awk 'NR==2 {print $4}')
if [ -n "$avail_kb" ]; then
  avail_mb=$((avail_kb / 1024))
  echo "  Free on ${HOME:-/}: ${avail_mb} MB"
  if [ "$avail_kb" -lt 1048576 ]; then
    echo "  ⚠ WARNING: Low free space (< 1 GB). Clear temp/cache before backup."
  fi
fi

# 4. Tools check
echo "--- Tools ---"
for tool in bash tar gzip sha256sum rsync find cp; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "  ✓ $tool"
  else
    echo "  ✗ $tool (missing)"
  fi
done

echo
echo "=== End of Health Check ==="
