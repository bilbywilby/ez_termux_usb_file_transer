#!/usr/bin/env bash
# droid_diag.sh — read-only diagnostic report for Android/Linux VM (droid) environments.
# Captures mounts, disk space, USB candidates, and home footprint.
set -euo pipefail
umask 077

OUT_DIR="${1:-${TMPDIR:-/tmp}}"
mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || date +%s)"
REPORT="$OUT_DIR/droid_diag_${STAMP}.txt"
TMP_REPORT="$(mktemp "$OUT_DIR/.droid_diag.XXXXXX")"
trap 'rm -f "$TMP_REPORT"' EXIT

section() { printf '\n=== %s ===\n' "$1"; }
run_cmd() {
  local label="$1"; shift
  section "$label"
  if "$@" 2>&1; then :; else printf '[exit=%s]\n' "$?"; fi
}

{
  printf 'droid_diag report utc=%s host=%s\n' "$STAMP" "$(hostname 2>/dev/null || echo unknown)"
  run_cmd 'identity & paths' sh -c 'id; pwd; pwd -P; printf "HOME=%s TMPDIR=%s\n" "${HOME:-}" "${TMPDIR:-}"'
  run_cmd 'os & kernel' sh -c 'uname -a; cat /etc/os-release 2>/dev/null || true'
  run_cmd 'df blocks' df -hP
  run_cmd 'df inodes' df -iP
  run_cmd 'proc/mounts' cat /proc/mounts
  run_cmd 'usb/removable mount filter' grep -E 'vfat|exfat|ntfs|fuseblk|media_rw|sdcard|usb' /proc/mounts
  run_cmd 'block devices' sh -c 'lsblk -f 2>/dev/null || ls -la /dev/sd* /dev/block/* /dev/mmcblk* 2>/dev/null || true'
  run_cmd 'candidate mount dirs' sh -c 'ls -ld /mnt/media_rw /mnt/media_rw/* /storage /storage/* /media /media/* /sdcard /mnt/shared "${HOME}/storage" 2>/dev/null || true'
  run_cmd 'home total size' du -sh "${HOME}"
  run_cmd 'top 25 entries in HOME' sh -c 'du -sk "${HOME}"/* "${HOME}"/.[!.]* 2>/dev/null | sort -n | tail -n 25'
  run_cmd 'zero-byte & swp/save artifacts in HOME' sh -c 'find "${HOME}" -maxdepth 2 \( -size 0 -o -name "*.swp" -o -name "*.save" \) -ls 2>/dev/null || true'
  run_cmd 'quota/ulimit hints' sh -c 'ulimit -a; command -v quota >/dev/null 2>&1 && quota -v 2>&1 || true'
} > "$TMP_REPORT"

chmod 0600 "$TMP_REPORT"
mv -f "$TMP_REPORT" "$REPORT"
trap - EXIT
printf 'Saved diagnostic report: %s (%s bytes)\n' "$REPORT" "$(wc -c < "$REPORT")"
