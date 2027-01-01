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
  echo "FOUND USB: $tgt"
  echo "  source: $src"
  echo "  type:   $fstype"
  echo "  opts:   $opts"
  if [ -d "$tgt" ]; then
    echo "  access: readable=$([ -r "$tgt" ] && echo yes || echo no) writable=$([ -w "$tgt" ] && echo yes || echo no)"
    df -h "$tgt" 2>/dev/null | awk 'NR==2 {print "  space:  "$2" total, "$3" used, "$4" free ("$5")"}' || true
    echo "  top-level:"
    ls -la "$tgt" 2>&1 | head -10 | sed 's/^/    /' || true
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

echo
if [ "$found" -eq 0 ]; then
  echo "RESULT: No USB/removable filesystem mount found."
  echo
  echo "What to try:"
  echo "  1. Plug in the USB drive and unlock your phone."
  echo "  2. On Termux: run 'termux-setup-storage' then check ~/storage/"
  echo "  3. Check mounts manually: grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts"
  echo "  4. In a VM/proot, USB may not be passed into this environment."
  echo "     Use /mnt/shared (shared storage) as a bridge, then copy to USB from Android."
  echo "     See docs/DROID_VM_BRIDGE.md"
else
  echo "RESULT: USB mount(s) found above."
  echo "Next step: use the mount path as --dest, e.g.:"
  echo "  bash ./ez_usb_transfer.sh --src \"\$HOME/projects\" --dest /mnt/media_rw/<UUID> --tar --split 4096m"
fi
