#!/usr/bin/env bash
# shizuku_check.sh — quick local check for Shizuku/Shevery/rish availability
set -euo pipefail

echo "=== Shizuku / Shevery route check ==="
echo

if command -v rish >/dev/null 2>&1; then
  echo "[ok] rish found: $(command -v rish)"
  echo "     Try: rish -c 'id'   (only if you expect Shizuku to be running)"
else
  echo "[..] rish not found in PATH"
fi

if command -v shizuku >/dev/null 2>&1; then
  echo "[ok] shizuku command found: $(command -v shizuku)"
else
  echo "[..] shizuku command not found"
fi

# Common Shevery/Shizuku app package hints (no root required; may fail harmlessly)
if command -v pm >/dev/null 2>&1; then
  echo
  echo "Package check (if pm available):"
  pm list packages 2>/dev/null | grep -E 'shizuku|shevery' || echo "  (no shizuku/shevery package visible via pm)"
fi

echo
echo "Hints:"
echo "- If Shevery/Shizuku is running, use it as a permission route for file/USB access."
echo "- In Droid VM/proot, Shizuku won't expose Android USB mounts; use /mnt/shared bridge."
echo "- See docs/SHIZUKU_SHEVERY_ROUTE.md"
