#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TMPDIR_TEST=""
TMPDIR_TEST2=""
cleanup() {
  [ -n "${TMPDIR_TEST:-}" ] && rm -rf -- "$TMPDIR_TEST"
  [ -n "${TMPDIR_TEST2:-}" ] && rm -rf -- "$TMPDIR_TEST2"
}
trap cleanup EXIT

echo "== bash -n =="
bash -n ez_usb_transfer.sh lib/utils.sh lib/detect.sh lib/transfer.sh scripts/*.sh
# Best-effort syntax checks for additional scripts/tests
for f in lib/manifest.sh lib/restore.sh lib/advisor.sh lib/archive.sh tests/*.sh install.sh sync-github.sh; do
  [ -f "$f" ] && bash -n "$f"
done

echo "== help =="
HELP_OUT="$(bash ez_usb_transfer.sh --help)"
printf '%s' "$HELP_OUT" >/dev/null
# basic sanity: no duplicate blocks
count=$(printf '%s\n' "$HELP_OUT" | grep -c 'Quick start:' || true)
if [ "$count" -ne 1 ]; then
  echo "FAIL: expected 1 Quick start block, got $count" >&2
  exit 1
fi

echo "== doctor =="
bash ez_usb_transfer.sh --doctor >/dev/null

echo "== find-usb =="
bash scripts/find_usb.sh >/dev/null

echo "== dry-run backup =="
TMPDIR_TEST="$(mktemp -d)"
mkdir -p "$TMPDIR_TEST/src" "$TMPDIR_TEST/dest"
echo hello > "$TMPDIR_TEST/src/file.txt"
bash ez_usb_transfer.sh --src "$TMPDIR_TEST/src" --dest "$TMPDIR_TEST/dest" --tar --dry-run --yes </dev/null >/dev/null
if ls "$TMPDIR_TEST/dest"/*.tar.gz >/dev/null 2>&1; then
  echo "FAIL: dry-run created archive" >&2; exit 1
fi

echo "== real tar backup + verify =="
bash ez_usb_transfer.sh --src "$TMPDIR_TEST/src" --dest "$TMPDIR_TEST/dest" --tar --yes </dev/null >/dev/null
ls "$TMPDIR_TEST/dest"/*.sha256 >/dev/null
SHA=$(ls "$TMPDIR_TEST/dest"/*.sha256 | head -n1)
bash ez_usb_transfer.sh --verify "$SHA" >/dev/null

echo "== normalize copy dry-run =="
TMPDIR_TEST2="$(mktemp -d)"
mkdir -p "$TMPDIR_TEST2/src" "$TMPDIR_TEST2/dest"
echo hello > "$TMPDIR_TEST2/src/test.txt"
chmod 755 "$TMPDIR_TEST2/src/test.txt"
bash ./scripts/normalize_and_copy.sh --src "$TMPDIR_TEST2/src" --dest "$TMPDIR_TEST2/dest" --dry-run

echo "SMOKE_OK"
