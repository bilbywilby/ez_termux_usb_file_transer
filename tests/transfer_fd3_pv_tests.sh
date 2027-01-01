#!/bin/sh
# POSIX shell test suite for lib/transfer.sh:
# - fd 3 closure on normal exit and error paths
# - EXIT/INT/TERM/HUP trap chaining without clobbering pre-existing handlers
# - single emission of pv fallback warning when rate limiting is requested

set -eu
LC_ALL=C
umask 077

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
TRANSFER_LIB="$REPO_ROOT/lib/transfer.sh"

[ -r "$TRANSFER_LIB" ] || {
  printf 'FAIL: missing transfer library: %s\n' "$TRANSFER_LIB" >&2
  exit 1
}

PASS_COUNT=0
FAIL_COUNT=0
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ez_transfer_test.XXXXXX")"
chmod 0700 "$WORK_DIR"

cleanup_work_dir() {
  # Avoid parent cleanup being triggered by subshell EXIT trap chaining in bash.
  if [ "${_TEST_MAIN_PID:-}" = "${BASHPID:-$$}" ]; then
    rm -rf -- "$WORK_DIR"
  fi
}
_TEST_MAIN_PID="${BASHPID:-$$}"
trap cleanup_work_dir EXIT

pass_case() {
  printf 'PASS: %s\n' "$1"
  PASS_COUNT=$((PASS_COUNT + 1))
}

fail_case() {
  printf 'FAIL: %s — %s\n' "$1" "$2" >&2
  FAIL_COUNT=$((FAIL_COUNT + 1))
}

# Build an isolated mock bin dir so tar/openssl are deterministic and offline.
MOCK_BIN="$WORK_DIR/bin"
mkdir -p "$MOCK_BIN"
chmod 0700 "$MOCK_BIN"

cat << 'EOF' > "$MOCK_BIN/tar"
#!/bin/sh
printf 'MOCK_TAR_PAYLOAD\n'
EOF
chmod 0700 "$MOCK_BIN/tar"

cat << 'EOF' > "$MOCK_BIN/openssl"
#!/bin/sh
# Verify fd 3 is readable and capture output path (-out <file>).
out_file=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "-out" ]; then
    out_file="$arg"
  fi
  prev="$arg"
done
if ! ( true <&3 ) 2>/dev/null; then
  printf 'openssl: fd 3 closed\n' >&2
  exit 2
fi
pass_line=""
IFS= read -r pass_line <&3 || true
if [ -z "$pass_line" ]; then
  printf 'openssl: empty passphrase on fd 3\n' >&2
  exit 3
fi
{
  printf 'ENC:%s:' "$pass_line"
  cat
} > "$out_file"
EOF
chmod 0700 "$MOCK_BIN/openssl"

# Compat bin: system utilities without pv (so pv fallback is deterministic)
COMPAT_BIN="$WORK_DIR/compatbin"
mkdir -p "$COMPAT_BIN"
chmod 0700 "$COMPAT_BIN"
for _d in /data/user/0/ai.antigem/files/usr/bin /usr/bin /bin; do
  [ -d "$_d" ] || continue
  for _x in "$_d"/*; do
    [ -e "$_x" ] || continue
    _b="${_x##*/}"
    [ "$_b" = "pv" ] && continue
    [ -e "$COMPAT_BIN/$_b" ] && continue
    ln -s "$_x" "$COMPAT_BIN/$_b" 2>/dev/null || true
  done
done

# ----------------------------------------------------------------------
# Test 1: fd 3 closure after successful archive_encrypt_stream()
# ----------------------------------------------------------------------
SRC_DIR="$WORK_DIR/src_ok"
mkdir -p "$SRC_DIR"
chmod 0700 "$SRC_DIR"
KEY_FILE="$WORK_DIR/key_ok"
printf 's3cr3t-pass\n' > "$KEY_FILE"
chmod 0600 "$KEY_FILE"
OUT_OK="$WORK_DIR/out_ok.enc"
FD3_STATUS_FILE="$WORK_DIR/fd3_ok.status"

(
  set +e
  PATH="$MOCK_BIN:$COMPAT_BIN"
  . "$TRANSFER_LIB"
  prepare_passphrase_fd3 keyfile "$KEY_FILE"
  archive_encrypt_stream "$SRC_DIR" "$OUT_OK" ""
  if ( true <&3 ) 2>/dev/null; then
    printf 'OPEN\n' > "$FD3_STATUS_FILE"
  else
    printf 'CLOSED\n' > "$FD3_STATUS_FILE"
  fi
)

if [ "$(cat "$FD3_STATUS_FILE" 2>/dev/null || true)" = "CLOSED" ] && [ -s "$OUT_OK" ]; then
  pass_case "fd3_closed_after_success"
else
  fail_case "fd3_closed_after_success" "status=$(cat "$FD3_STATUS_FILE" 2>/dev/null || true)"
fi

# ----------------------------------------------------------------------
# Test 2: fd 3 closure and temp cleanup on prepare error path
# ----------------------------------------------------------------------
BAD_OUT="$WORK_DIR/out_err.enc"
ERR_STATUS_FILE="$WORK_DIR/fd3_err.status"

set +e
(
  set +e
  PATH="$MOCK_BIN:$COMPAT_BIN"
  . "$TRANSFER_LIB"
  prepare_passphrase_fd3 keyfile "$WORK_DIR/nonexistent_key" >/dev/null 2>&1
  rc=$?
  if ( true <&3 ) 2>/dev/null; then
    printf 'OPEN:%d\n' "$rc" > "$ERR_STATUS_FILE"
  else
    printf 'CLOSED:%d\n' "$rc" > "$ERR_STATUS_FILE"
  fi
)
set -e

if [ "$(cat "$ERR_STATUS_FILE" 2>/dev/null || true)" = "CLOSED:1" ] && [ ! -e "$BAD_OUT" ]; then
  pass_case "fd3_closed_on_prepare_error"
else
  fail_case "fd3_closed_on_prepare_error" "status=$(cat "$ERR_STATUS_FILE" 2>/dev/null || true)"
fi

# ----------------------------------------------------------------------
# Test 3: trap chaining preserves prior EXIT handler (best-effort; needs trap -p)
# ----------------------------------------------------------------------
MARKER_FILE="$WORK_DIR/prev_exit_ran"
if ( trap -p EXIT ) >/dev/null 2>&1; then
  (
    set +e
    PATH="$MOCK_BIN:$PATH"
    . "$TRANSFER_LIB"
    trap 'printf "PREV_EXIT\n" > "'"$MARKER_FILE"'"' EXIT
    prepare_passphrase_fd3 passphrase "ephemeral-secret"
    # Leave fd 3 open intentionally into process exit; _ez_on_exit must close it.
  )

  if [ -f "$MARKER_FILE" ] && grep -qx 'PREV_EXIT' "$MARKER_FILE"; then
    pass_case "exit_trap_chaining"
  else
    fail_case "exit_trap_chaining" "previous EXIT handler did not execute"
  fi
else
  pass_case "exit_trap_chaining_skipped_no_trap_p"
fi

# ----------------------------------------------------------------------
# Test 4: pv fallback emits warning exactly once when --limit-rate is requested
# ----------------------------------------------------------------------
PV_STDERR="$WORK_DIR/pv_warn.err"
OUT_PV="$WORK_DIR/out_pv.enc"
PV_RC=0

set +e
(
  set +e
  PATH="$MOCK_BIN:$COMPAT_BIN"
  . "$TRANSFER_LIB"
  prepare_passphrase_fd3 keyfile "$KEY_FILE"
  archive_encrypt_stream "$SRC_DIR" "$OUT_PV" "4m"
) 2> "$PV_STDERR"
PV_RC=$?
set -e

WARN_COUNT="$(grep -c '^warning: pv not found; transferring without rate limiting$' "$PV_STDERR" 2>/dev/null || true)"
if [ "$PV_RC" -eq 0 ] && [ "$WARN_COUNT" -eq 1 ] && [ -s "$OUT_PV" ]; then
  pass_case "pv_fallback_single_warning"
else
  fail_case "pv_fallback_single_warning" "rc=$PV_RC count=$WARN_COUNT stderr=$(cat "$PV_STDERR" 2>/dev/null || true)"
fi

# ----------------------------------------------------------------------
# Test 5: no pv warning when limit_rate is omitted
# ----------------------------------------------------------------------
NOPV_STDERR="$WORK_DIR/nopv.err"
OUT_NOPV="$WORK_DIR/out_novl.enc"

(
  set +e
  PATH="$MOCK_BIN:$COMPAT_BIN"
  . "$TRANSFER_LIB"
  prepare_passphrase_fd3 keyfile "$KEY_FILE"
  archive_encrypt_stream "$SRC_DIR" "$OUT_NOPV" ""
) 2> "$NOPV_STDERR"

if [ ! -s "$NOPV_STDERR" ] && [ -s "$OUT_NOPV" ]; then
  pass_case "no_pv_warning_without_limit"
else
  fail_case "no_pv_warning_without_limit" "stderr=$(cat "$NOPV_STDERR" 2>/dev/null || true)"
fi

# ----------------------------------------------------------------------
# Summary
# ----------------------------------------------------------------------
printf 'Transfer tests: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
