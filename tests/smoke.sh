#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "== bash -n =="
bash -n ez_usb_transfer.sh lib/utils.sh lib/detect.sh lib/transfer.sh scripts/*.sh

echo "== help =="
bash ez_usb_transfer.sh --help >/dev/null

echo "== doctor =="
bash ez_usb_transfer.sh --doctor >/dev/null

echo "== find-usb =="
bash scripts/find_usb.sh >/dev/null

echo "== dry-run backup =="
TMPDIR_TEST="$(mktemp -d)"
mkdir -p "$TMPDIR_TEST/src" "$TMPDIR_TEST/dest"
echo hello > "$TMPDIR_TEST/src/file.txt"
# dry run should not create archive
bash ez_usb_transfer.sh --src "$TMPDIR_TEST/src" --dest "$TMPDIR_TEST/dest" --tar --dry-run --yes </dev/null >/dev/null || true
if ls "$TMPDIR_TEST/dest"/*.tar.gz >/dev/null 2>&1; then
  echo "FAIL: dry-run created archive" >&2; exit 1
fi

echo "== real tar backup + verify =="
bash ez_usb_transfer.sh --src "$TMPDIR_TEST/src" --dest "$TMPDIR_TEST/dest" --tar --yes </dev/null >/dev/null
ls "$TMPDIR_TEST/dest"/*.sha256 >/dev/null
SHA=$(ls "$TMPDIR_TEST/dest"/*.sha256 | head -n1)
bash ez_usb_transfer.sh --verify "$SHA" >/dev/null

echo "== restore dry-run ==

# quick sanity: normalize a small dir; expect 0 errors if DRY_RUN
TMPDIR_TEST="$(mktemp -d)"
mkdir -p "$TMPDIR_TEST/src" "$TMPDIR_TEST/dest"
echo hello > "$TMPDIR_TEST/src/test.txt"
chmod 755 "$TMPDIR_TEST/src/test.txt"
bash ./scripts/normalize_and_copy.sh --src "$TMPDIR_TEST/src" --dest "$TMPDIR_TEST/dest" --dry-run
if ls "$TMPDIR_TEST/dest"/*.txt 2>/dev/null; then
  echo "NOTE: dry-run left files (expected)";
else
  echo "DRY_RUN cleaned dest (ok)";
fi
rm -rf "$TMPDIR_TEST"
== restore dry-run =="
ARCH=$(ls "$TMPDIR_TEST/dest"/*.tar.gz | head -n1)
mkdir -p "$TMPDIR_TEST/restore"
bash ez_usb_transfer.sh --restore "$ARCH" --to "$TMPDIR_TEST/restore" --dry-run --yes </dev/null >/dev/null

echo "SMOKE_OK"
rm -rf "$TMPDIR_TEST"
