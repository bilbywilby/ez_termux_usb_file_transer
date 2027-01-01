#!/usr/bin/env bash
# find_usb.sh — locate USB/removable mount points on Android/Termux/proot
set -euo pipefail

echo "=== USB/Removable mounts (from /proc/mounts) ==="
found=0
while read -r src tgt fstype opts _rest; do
  case "$fstype" in
    vfat|exfat|ntfs|ntfs3|fuseblk|sdfat) ;;
    *) continue ;;
  esac
  case "$tgt" in
    /mnt/media_rw/*|/storage/*|/media/*) ;;
    *) continue ;;
  esac
  echo "MOUNT: $tgt"
  echo "  source: $src"
  echo "  type:   $fstype"
  echo "  opts:   $opts"
  if [ -d "$tgt" ]; then
    echo "  access: readable=$([ -r "$tgt" ] && echo yes || echo no) writable=$([ -w "$tgt" ] && echo yes || echo no)"
    df -h "$tgt" 2>/dev/null | awk 'NR==2 {print "  space:  "$2" total, "$3" used, "$4" free ("$5")"}' || true
    echo "  top-level:"
    ls -la "$tgt" 2>&1 | head -10 | sed 's/^/    /'
  fi
  echo
  found=1
done < /proc/mounts

echo "=== Common candidate directories ==="
for cand in /mnt/media_rw/* /storage/* /media/* "$HOME"/storage/external-*; do
  [ -e "$cand" ] || continue
  echo "CANDIDATE: $cand"
  ls -ld "$cand" 2>&1 | sed 's/^/  /' || true
done

if [ "$found" -eq 0 ]; then
  echo
  echo "No USB/removable filesystem mount found."
  echo "Checks:"
  echo "  - Is the drive plugged in and unlocked?"
  echo "  - On Android, look for /mnt/media_rw/<UUID> (e.g. A6A0-C17C)"
  echo "  - In Termux: termux-setup-storage && ls ~/storage/"
  echo "  - In proot/VM: USB may not be passed into this namespace."
  echo "    Use /mnt/shared (virtiofs/shared storage) as a bridge, then copy to USB from Android side."
  echo "  - Debug: grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts"
fi
