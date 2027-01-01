#!/bin/sh
# Portable POSIX sh verification harness for lib/restore.sh under ash, dash, or busybox sh.
# Usage:
#   sh tests/test_restore_ash.sh
#   SHELL_BIN=dash sh tests/test_restore_ash.sh
#   SHELL_BIN="busybox ash" sh tests/test_restore_ash.sh

set -eu
umask 077

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "${SCRIPT_DIR}/.." && pwd)"
RESTORE_LIB="${REPO_ROOT}/lib/restore.sh"

SHELL_BIN="${SHELL_BIN:-}"
if [ -z "$SHELL_BIN" ]; then
  if command -v dash >/dev/null 2>&1; then
    SHELL_BIN="dash"
  elif command -v ash >/dev/null 2>&1; then
    SHELL_BIN="ash"
  elif command -v busybox >/dev/null 2>&1; then
    SHELL_BIN="busybox ash"
  else
    SHELL_BIN="sh"
  fi
fi

# Re-exec under the target shell once so every assertion runs in the actual interpreter.
if [ "${_EZ_IN_TARGET_SHELL:-0}" -ne 1 ]; then
  _EZ_IN_TARGET_SHELL=1
  export _EZ_IN_TARGET_SHELL SHELL_BIN
  # shellcheck disable=SC2086
  exec ${SHELL_BIN} "$0" "$@"
fi

BASE_TMP="${TMPDIR:-${PREFIX:-/tmp}/tmp}"
[ -d "$BASE_TMP" ] || BASE_TMP="/tmp"

SUITE_TMP="$(mktemp -d "${BASE_TMP}/ez_restore_test.XXXXXX")"
chmod 0700 "$SUITE_TMP"

PASS_COUNT=0
FAIL_COUNT=0

suite_cleanup() {
  rm -rf -- "$SUITE_TMP"
}
trap 'suite_cleanup' EXIT HUP INT TERM

record_pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

record_fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s -- %s\n' "$1" "$2" >&2
}

hash_file_sha256() {
  target="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$target" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 -- "$target" | awk '{print $1}'
  else
    printf 'error: no sha256 tool available\n' >&2
    return 1
  fi
}

make_fixture_env() {
  case_dir="$1"
  mkdir -p -- "${case_dir}/src_tree/sub" "${case_dir}/bundle" "${case_dir}/restore" "${case_dir}/tmp"
  chmod 0700 -- "${case_dir}/src_tree" "${case_dir}/src_tree/sub" "${case_dir}/bundle" "${case_dir}/restore" "${case_dir}/tmp"
  printf 'hello-restore\n' > "${case_dir}/src_tree/sub/note.txt"
}

build_tar_payload() {
  work_dir="$1"
  out_tar="$2"
  mode="$3"

  case "$mode" in
    safe)
      tar -cf "$out_tar" -C "${work_dir}/src_tree" sub
      ;;
    dotdot)
      if command -v python3 >/dev/null 2>&1; then
        PYTHONDONTWRITEBYTECODE=1 python3 - "$out_tar" <<'PYEOF'
import io, sys, tarfile
out_path = sys.argv[1]
with tarfile.open(out_path, "w") as tf:
    data = b"pwn\n"
    info = tarfile.TarInfo(name="../escaped.txt")
    info.size = len(data)
    tf.addfile(info, io.BytesIO(data))
PYEOF
      else
        tar -cf "$out_tar" -C "${work_dir}/src_tree" sub
      fi
      ;;
    absolute)
      if command -v python3 >/dev/null 2>&1; then
        PYTHONDONTWRITEBYTECODE=1 python3 - "$out_tar" <<'PYEOF'
import io, sys, tarfile
out_path = sys.argv[1]
with tarfile.open(out_path, "w") as tf:
    data = b"abs\n"
    info = tarfile.TarInfo(name="/tmp/abs_escaped.txt")
    info.size = len(data)
    tf.addfile(info, io.BytesIO(data))
PYEOF
      else
        tar -cf "$out_tar" -C "${work_dir}/src_tree" sub
      fi
      ;;
  esac
}

write_manifest() {
  bundle_dir="$1"
  artifact_name="$2"
  crlf="$3"
  poison_dotdot="$4"

  digest="$(hash_file_sha256 "${bundle_dir}/${artifact_name}")"
  entry_name="$artifact_name"
  if [ "$poison_dotdot" -eq 1 ]; then
    entry_name="../${artifact_name}"
  fi

  if [ "$crlf" -eq 1 ]; then
    printf '%s  %s\r\n' "$digest" "$entry_name" > "${bundle_dir}/MANIFEST.sha256"
  else
    printf '%s  %s\n' "$digest" "$entry_name" > "${bundle_dir}/MANIFEST.sha256"
  fi
}

# Build a runner snippet that sources lib/restore.sh inside a stripped/adapted subshell
# so tests do not mutate the harness's own traps or require a live OpenSSL cipher.
run_case_harness() {
  case_dir="$1"
  tar_mode="$2"
  crlf_manifest="$3"
  poison_manifest="$4"
  force_mid_trap="$5"
  out_log="$6"

  make_fixture_env "$case_dir"
  raw_tar="${case_dir}/raw.tar"
  build_tar_payload "$case_dir" "$raw_tar" "$tar_mode"

  # Store deterministic "encrypted" payload bytes for stubbed decryption.
  cp -- "$raw_tar" "${case_dir}/bundle/archive.tar.enc"
  write_manifest "${case_dir}/bundle" "archive.tar.enc" "$crlf_manifest" "$poison_manifest"

  runner="${case_dir}/run_case.sh"
  cat > "$runner" <<'EOF'
set -eu
umask 077

RESTORE_LIB="$1"
CASE_DIR="$2"
FORCE_MID_TRAP="$3"

export TMPDIR="${CASE_DIR}/tmp"
export LC_ALL=C

# Load lib/restore.sh but strip its top-level `set -eu` / `trap` side effects if sourced
# directly, or adapt via a sanitized copy inside CASE_DIR/tmp.
ADAPTED_LIB="${CASE_DIR}/tmp/restore_adapted.sh"
awk '
  /^set -eu$/ { next }
  /^umask 077$/ { next }
  /^trap .* EXIT/ { next }
  { print }
' "$RESTORE_LIB" > "$ADAPTED_LIB"

# Source adapted lib first, then override with stubs (lib may define run_pv_decrypt_stage etc.)
. "$ADAPTED_LIB"

# Provide stubbed passphrase + decrypt stages using fd 3 and staging files.
prepare_passphrase_fd3() {
  EZ_PASSPHRASE_FILE="$(mktemp "${TMPDIR}/ez_pass.XXXXXX")"
  chmod 0600 -- "$EZ_PASSPHRASE_FILE"
  printf 'test-secret\n' > "$EZ_PASSPHRASE_FILE"
  exec 3< "$EZ_PASSPHRASE_FILE"
}

_ez_cleanup_passphrase() {
  exec 3<&- 2>/dev/null || true
  if [ -n "${EZ_PASSPHRASE_FILE:-}" ] && [ -e "$EZ_PASSPHRASE_FILE" ]; then
    rm -f -- "$EZ_PASSPHRASE_FILE"
  fi
  EZ_PASSPHRASE_FILE=""
}

run_pv_decrypt_stage() {
  staged_enc="$1"
  staged_tar="$2"
  _limit="$3"
  _status_prefix="$4"

  # Read from fd 3 to prove descriptor wiring is live during decryption.
  IFS= read -r _secret <&3 || true
  cat -- "$staged_enc" > "$staged_tar"

  if [ "$FORCE_MID_TRAP" -eq 1 ]; then
    # Simulate an interrupted/aborted restore after staging files & fd 3 are open.
    kill -INT "$$"
  fi
}

restore_encrypted_bundle "${CASE_DIR}/bundle" "${CASE_DIR}/restore" "archive.tar.enc"
EOF

  set +e
  # shellcheck disable=SC2086
  ${SHELL_BIN} "$runner" "$RESTORE_LIB" "$case_dir" "$force_mid_trap" >"$out_log" 2>&1
  rc=$?
  set -e
  return "$rc"
}

assert_scratch_clean() {
  case_dir="$1"
  case_name="$2"
  # Check for all possible leftover temp file patterns
  leftovers="$(find "${case_dir}/tmp" -maxdepth 1 \( -name 'ez_enc.*' -o -name 'ez_tar.*' -o -name 'ez_rc.*' -o -name 'ez_pass.*' -o -name 'ez_list.*' -o -name 'ez_manifest.*' -o -name 'ez_manifest_canon.*' \) 2>/dev/null || true)"
  if [ -n "$leftovers" ]; then
    record_fail "$case_name" "leftover temp files in TMPDIR: $leftovers"
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Case 1: Path-traversal rejection (../escaped.txt)
# ---------------------------------------------------------------------------
if command -v python3 >/dev/null 2>&1; then
  C1="${SUITE_TMP}/case1_dotdot"
  LOG1="${SUITE_TMP}/case1.log"
  if run_case_harness "$C1" "dotdot" 0 0 0 "$LOG1"; then
    record_fail "path-traversal ../ rejection" "expected non-zero exit, got 0"
  else
    if [ ! -e "${SUITE_TMP}/escaped.txt" ] && [ ! -e "${C1}/escaped.txt" ] && assert_scratch_clean "$C1" "path-traversal ../ rejection"; then
      record_pass "path-traversal ../ rejection"
    fi
  fi

  # -------------------------------------------------------------------------
  # Case 2: Absolute path rejection (/tmp/abs_escaped.txt)
  # -------------------------------------------------------------------------
  C2="${SUITE_TMP}/case2_abs"
  LOG2="${SUITE_TMP}/case2.log"
  if run_case_harness "$C2" "absolute" 0 0 0 "$LOG2"; then
    record_fail "absolute tar entry rejection" "expected non-zero exit, got 0"
  else
    if assert_scratch_clean "$C2" "absolute tar entry rejection"; then
      record_pass "absolute tar entry rejection"
    fi
  fi
else
  printf 'SKIP: path-traversal/absolute tar fixture builders require python3\n' >&2
fi

# ---------------------------------------------------------------------------
# Case 3: CRLF manifest rejection
# ---------------------------------------------------------------------------
C3="${SUITE_TMP}/case3_crlf"
LOG3="${SUITE_TMP}/case3.log"
if run_case_harness "$C3" "safe" 1 0 0 "$LOG3"; then
  record_fail "CRLF manifest rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C3" "CRLF manifest rejection"; then
    record_pass "CRLF manifest rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 4: Unsafe .. path inside MANIFEST.sha256
# ---------------------------------------------------------------------------
C4="${SUITE_TMP}/case4_manifest_dotdot"
LOG4="${SUITE_TMP}/case4.log"
if run_case_harness "$C4" "safe" 0 1 0 "$LOG4"; then
  record_fail "manifest .. path rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C4" "manifest .. path rejection"; then
    record_pass "manifest .. path rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 5: EXIT / INT trap temp-file cleanup
# ---------------------------------------------------------------------------
C5="${SUITE_TMP}/case5_trap_cleanup"
LOG5="${SUITE_TMP}/case5.log"
if run_case_harness "$C5" "safe" 0 0 1 "$LOG5"; then
  record_fail "EXIT/INT trap cleanup" "expected non-zero exit after SIGINT, got 0"
else
  if assert_scratch_clean "$C5" "EXIT/INT trap cleanup"; then
    record_pass "EXIT/INT trap cleanup"
  fi
fi

# ---------------------------------------------------------------------------
# Case 6: Happy-path restore + manifest verification
# ---------------------------------------------------------------------------
C6="${SUITE_TMP}/case6_happy"
LOG6="${SUITE_TMP}/case6.log"
if run_case_harness "$C6" "safe" 0 0 0 "$LOG6"; then
  if [ -f "${C6}/restore/sub/note.txt" ] && assert_scratch_clean "$C6" "happy-path restore"; then
    record_pass "happy-path restore"
  else
    record_fail "happy-path restore" "missing restored note.txt"
  fi
else
  record_fail "happy-path restore" "unexpected failure: $(cat "$LOG6")"
fi

# Helper: run a case with a custom manifest payload (overrides write_manifest output)
run_case_harness_custom_manifest() {
  case_dir="$1"
  tar_mode="$2"
  manifest_payload="$3"
  out_log="$4"

  make_fixture_env "$case_dir"
  raw_tar="${case_dir}/raw.tar"
  build_tar_payload "$case_dir" "$raw_tar" "$tar_mode"
  cp -- "$raw_tar" "${case_dir}/bundle/archive.tar.enc"
  printf '%s' "$manifest_payload" > "${case_dir}/bundle/MANIFEST.sha256"

  runner="${case_dir}/run_case.sh"
  cat > "$runner" <<'EOF'
set -eu
umask 077

RESTORE_LIB="$1"
CASE_DIR="$2"
FORCE_MID_TRAP="$3"

export TMPDIR="${CASE_DIR}/tmp"
export LC_ALL=C

ADAPTED_LIB="${CASE_DIR}/tmp/restore_adapted.sh"
awk '
  /^set -eu$/ { next }
  /^umask 077$/ { next }
  /^trap .* EXIT/ { next }
  { print }
' "$RESTORE_LIB" > "$ADAPTED_LIB"

. "$ADAPTED_LIB"

# Override with stubs (lib may define run_pv_decrypt_stage etc.)
prepare_passphrase_fd3() {
  EZ_PASSPHRASE_FILE="$(mktemp "${TMPDIR}/ez_pass.XXXXXX")"
  chmod 0600 -- "$EZ_PASSPHRASE_FILE"
  printf 'test-secret\n' > "$EZ_PASSPHRASE_FILE"
  exec 3< "$EZ_PASSPHRASE_FILE"
}

_ez_cleanup_passphrase() {
  exec 3<&- 2>/dev/null || true
  if [ -n "${EZ_PASSPHRASE_FILE:-}" ] && [ -e "$EZ_PASSPHRASE_FILE" ]; then
    rm -f -- "$EZ_PASSPHRASE_FILE"
  fi
  EZ_PASSPHRASE_FILE=""
}

run_pv_decrypt_stage() {
  staged_enc="$1"
  staged_tar="$2"
  _limit="$3"
  _status_prefix="$4"
  IFS= read -r _secret <&3 || true
  cat -- "$staged_enc" > "$staged_tar"
  if [ "$FORCE_MID_TRAP" -eq 1 ]; then
    kill -INT "$$"
  fi
}
restore_encrypted_bundle "${CASE_DIR}/bundle" "${CASE_DIR}/restore" "archive.tar.enc"
EOF

  set +e
  # shellcheck disable=SC2086
  ${SHELL_BIN} "$runner" "$RESTORE_LIB" "$case_dir" "0" >"$out_log" 2>&1
  rc=$?
  set -e
  return "$rc"
}

# Need a reference hash from a valid safe bundle (case 6 gives us one)
HEX_A="$(hash_file_sha256 "${SUITE_TMP}/case6_happy/bundle/archive.tar.enc")"
HEX_UPPER="$(printf '%s' "$HEX_A" | tr 'a-f' 'A-F')"

# ---------------------------------------------------------------------------
# Case 7: Duplicate target filenames
# ---------------------------------------------------------------------------
C7="${SUITE_TMP}/case7_dup_target"
LOG7="${SUITE_TMP}/case7.log"
MANIFEST_DUP="$(printf '%s  archive.tar.enc\n%s  archive.tar.enc\n' "$HEX_A" "$HEX_A")"
if run_case_harness_custom_manifest "$C7" "safe" "$MANIFEST_DUP" "$LOG7"; then
  record_fail "manifest duplicate target rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C7" "manifest duplicate target rejection"; then
    record_pass "manifest duplicate target rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 8: Uppercase SHA-256 digest
# ---------------------------------------------------------------------------
C8="${SUITE_TMP}/case8_upper_hex"
LOG8="${SUITE_TMP}/case8.log"
MANIFEST_UPPER="$(printf '%s  archive.tar.enc\n' "$HEX_UPPER")"
if run_case_harness_custom_manifest "$C8" "safe" "$MANIFEST_UPPER" "$LOG8"; then
  record_fail "manifest uppercase digest rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C8" "manifest uppercase digest rejection"; then
    record_pass "manifest uppercase digest rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 9: Leading space on manifest line
# ---------------------------------------------------------------------------
C9="${SUITE_TMP}/case9_leading_space"
LOG9="${SUITE_TMP}/case9.log"
MANIFEST_LEAD="$(printf ' %s  archive.tar.enc\n' "$HEX_A")"
if run_case_harness_custom_manifest "$C9" "safe" "$MANIFEST_LEAD" "$LOG9"; then
  record_fail "manifest leading space rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C9" "manifest leading space rejection"; then
    record_pass "manifest leading space rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 10: Trailing space on manifest line
# ---------------------------------------------------------------------------
C10="${SUITE_TMP}/case10_trailing_space"
LOG10="${SUITE_TMP}/case10.log"
MANIFEST_TRAIL="$(printf '%s  archive.tar.enc \n' "$HEX_A")"
if run_case_harness_custom_manifest "$C10" "safe" "$MANIFEST_TRAIL" "$LOG10"; then
  record_fail "manifest trailing space rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C10" "manifest trailing space rejection"; then
    record_pass "manifest trailing space rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 11: Reject manifest containing both archive.tar.enc and ./archive.tar.enc
# ---------------------------------------------------------------------------
C11="${SUITE_TMP}/case11_dot_slash_collision"
LOG11="${SUITE_TMP}/case11.log"
MANIFEST_COLLISION="$(printf '%s  archive.tar.enc\n%s  ./archive.tar.enc\n' "$HEX_A" "$HEX_A")"
if run_case_harness_custom_manifest "$C11" "safe" "$MANIFEST_COLLISION" "$LOG11"; then
  record_fail "manifest ./ collision rejection" "expected non-zero exit, got 0"
else
  if assert_scratch_clean "$C11" "manifest ./ collision rejection"; then
    record_pass "manifest ./ collision rejection"
  fi
fi

# ---------------------------------------------------------------------------
# Case 12: Accept lone ./archive.tar.enc after canonicalization
# ---------------------------------------------------------------------------
C12="${SUITE_TMP}/case12_lone_dot_slash"
LOG12="${SUITE_TMP}/case12.log"
# Build case first to compute hash of its own archive
make_fixture_env "$C12"
raw_tar12="${C12}/raw.tar"
build_tar_payload "$C12" "$raw_tar12" "safe"
cp -- "$raw_tar12" "${C12}/bundle/archive.tar.enc"
HEX_C12="$(hash_file_sha256 "${C12}/bundle/archive.tar.enc")"
printf '%s  ./archive.tar.enc\n' "$HEX_C12" > "${C12}/bundle/MANIFEST.sha256"
runner12="${C12}/run_case.sh"
cat > "$runner12" <<'EOF'
set -eu
umask 077

RESTORE_LIB="$1"
CASE_DIR="$2"
FORCE_MID_TRAP="$3"

export TMPDIR="${CASE_DIR}/tmp"
export LC_ALL=C

ADAPTED_LIB="${CASE_DIR}/tmp/restore_adapted.sh"
awk '
  /^set -eu$/ { next }
  /^umask 077$/ { next }
  /^trap .* EXIT/ { next }
  { print }
' "$RESTORE_LIB" > "$ADAPTED_LIB"

. "$ADAPTED_LIB"

prepare_passphrase_fd3() {
  EZ_PASSPHRASE_FILE="$(mktemp "${TMPDIR}/ez_pass.XXXXXX")"
  chmod 0600 -- "$EZ_PASSPHRASE_FILE"
  printf 'test-secret\n' > "$EZ_PASSPHRASE_FILE"
  exec 3< "$EZ_PASSPHRASE_FILE"
}

_ez_cleanup_passphrase() {
  exec 3<&- 2>/dev/null || true
  if [ -n "${EZ_PASSPHRASE_FILE:-}" ] && [ -e "$EZ_PASSPHRASE_FILE" ]; then
    rm -f -- "$EZ_PASSPHRASE_FILE"
  fi
  EZ_PASSPHRASE_FILE=""
}

run_pv_decrypt_stage() {
  staged_enc="$1"
  staged_tar="$2"
  _limit="$3"
  _status_prefix="$4"
  IFS= read -r _secret <&3 || true
  cat -- "$staged_enc" > "$staged_tar"
}

restore_encrypted_bundle "${CASE_DIR}/bundle" "${CASE_DIR}/restore" "archive.tar.enc"
EOF
set +e
# shellcheck disable=SC2086
${SHELL_BIN} "$runner12" "$RESTORE_LIB" "$C12" "0" >"$LOG12" 2>&1
rc12=$?
set -e
if [ "$rc12" -eq 0 ]; then
  if [ -f "${C12}/restore/sub/note.txt" ] && assert_scratch_clean "$C12" "manifest lone ./ acceptance"; then
    record_pass "manifest lone ./ acceptance"
  else
    record_fail "manifest lone ./ acceptance" "restore succeeded but expected file or cleanup missing"
  fi
else
  record_fail "manifest lone ./ acceptance" "unexpected failure: $(cat "$LOG12")"
fi

printf '\nSummary (%s): %d passed, %d failed\n' "$SHELL_BIN" "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
