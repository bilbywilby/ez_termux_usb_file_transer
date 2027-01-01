#!/usr/bin/env bash
# restore.sh — POSIX-compatible encrypted-archive restore for BusyBox ash & Android Termux
# Requires: set -eu, umask 077, and _ez_cleanup_passphrase from lib/transfer.sh

set -eu
umask 077

# ---------------------------------------------------------------------------
# Exit-state capture around pipelines (pipefail equivalent)
# ---------------------------------------------------------------------------
run_pv_decrypt_stage() {
  staged_enc="$1"
  staged_tar="$2"
  limit_rate="$3"
  status_prefix="$4"

  if [ -n "$limit_rate" ] && command -v pv >/dev/null 2>&1; then
    (
      pv -L "$limit_rate" -- "$staged_enc"
      printf '%s\n' "$?" > "${status_prefix}.pv"
    ) | (
      openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass fd:3 3<&3 > "$staged_tar"
      printf '%s\n' "$?" > "${status_prefix}.ssl"
    )
    read -r pv_rc < "${status_prefix}.pv" 2>/dev/null || pv_rc=1
    read -r ssl_rc < "${status_prefix}.ssl" 2>/dev/null || ssl_rc=1
    [ "$pv_rc" -eq 0 ] && [ "$ssl_rc" -eq 0 ]
  else
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass fd:3 -in "$staged_enc" 3<&3 > "$staged_tar"
  fi
}

# ---------------------------------------------------------------------------
# State-flag cleanup (replaces trap -p parsing)
# ---------------------------------------------------------------------------
EZ_RESTORE_CLEANED=0
EZ_STAGED_ENC=""
EZ_STAGED_TAR=""
EZ_STATUS_PREFIX=""

_ez_scrub_file() {
  target="$1"
  [ -n "$target" ] && [ -e "$target" ] || return 0
  if command -v shred >/dev/null 2>&1; then
    shred -n 1 -u -- "$target" 2>/dev/null || rm -f -- "$target"
  else
    : > "$target" 2>/dev/null || true
    rm -f -- "$target"
  fi
}

_ez_restore_cleanup() {
  [ "${EZ_RESTORE_CLEANED:-0}" -eq 0 ] || return 0
  EZ_RESTORE_CLEANED=1

  exec 3<&- 2>/dev/null || true
  _ez_scrub_file "${EZ_STAGED_ENC:-}"
  _ez_scrub_file "${EZ_STAGED_TAR:-}"
  rm -f -- "${EZ_STATUS_PREFIX:-}" "${EZ_STATUS_PREFIX:-}.pv" "${EZ_STATUS_PREFIX:-}.ssl" 2>/dev/null || true

  if command -v _ez_cleanup_passphrase >/dev/null 2>&1; then
    _ez_cleanup_passphrase
  fi
}

# ---------------------------------------------------------------------------
# Manifest verification (POSIX-safe: strict format, no CRLF, no traversal)
# ---------------------------------------------------------------------------
_ez_manifest_canonical_target() {
  # Canonicalize a manifest target name for duplicate detection.
  # Accepts a single leading "./" (common sha256sum form) and collapses it.
  # Rejects empty, absolute, traversal, backslash, and embedded control chars.
  t="$1"
  case "$t" in
    ''|*'\\'* ) return 1 ;;
  esac
  # Disallow leading/trailing whitespace in the target token
  case "$t" in
    ' '*|*"	"*) return 1 ;;
  esac
  # Strip a single leading ./ for canonical comparison (sha256sum emits this sometimes)
  case "$t" in
    ./*) t="${t#./}" ;;
  esac
  case "$t" in
    ''|/*|../*|*/../*|../*|*/..|..) return 1 ;;
  esac
  printf '%s\n' "$t"
}

_ez_verify_manifest_file() {
  bundle_dir="$1"
  manifest_path="${bundle_dir}/MANIFEST.sha256"
  scratch_dir="$2"

  [ -f "$manifest_path" ] && [ ! -L "$manifest_path" ] || {
    printf 'error: missing or symlinked MANIFEST.sha256: %s\n' "$manifest_path" >&2
    return 1
  }

  # Reject CRLF / bare CR bytes on the raw manifest before any normalization.
  if LC_ALL=C awk '
    BEGIN { cr = sprintf("%c", 13) }
    index($0, cr) > 0 { bad = 1; exit 1 }
    END { exit(bad ? 1 : 0) }
  ' < "$manifest_path"; then
    :
  else
    printf 'error: CRLF or CR line endings rejected in MANIFEST.sha256: %s\n' "$manifest_path" >&2
    return 1
  fi

  sanitized_manifest="$(mktemp "${scratch_dir}/ez_manifest.XXXXXX")"
  seen_targets="$(mktemp "${scratch_dir}/ez_manifest_seen.XXXXXX")"
  : > "$seen_targets"

  # Strict line format: <64 lowercase hex><two spaces><target>
  # Also reject leading/trailing spaces on the line.
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    # Reject leading or trailing whitespace
    case "$line" in
      ' '*|*"	"*|*' '|*"	")
        rm -f -- "$sanitized_manifest" "$seen_targets"
        printf 'error: malformed manifest line (leading/trailing whitespace): %s\n' "$line" >&2
        return 1
        ;;
    esac

    # Must be: 64 lowercase hex + two spaces + target
    hash_part=""
    target_part=""
    # Extract hash (first 64 chars) and verify separator + target
    hash_part=$(printf '%s\n' "$line" | LC_ALL=C sed -n 's/^\([0-9a-f]\{64\}\)  \(.*\)$/\1/p')
    target_part=$(printf '%s\n' "$line" | LC_ALL=C sed -n 's/^\([0-9a-f]\{64\}\)  \(.*\)$/\2/p')
    if [ -z "$hash_part" ] || [ -z "$target_part" ]; then
      rm -f -- "$sanitized_manifest" "$seen_targets"
      printf 'error: malformed manifest line (expected "<64-lowercase-hex>  <name>"): %s\n' "$line" >&2
      return 1
    fi

    canon_target="$(_ez_manifest_canonical_target "$target_part")" || {
      rm -f -- "$sanitized_manifest" "$seen_targets"
      printf 'error: unsafe path in MANIFEST.sha256: %s\n' "$line" >&2
      return 1
    }

    # Reject duplicate targets (after canonicalization, so foo and ./foo collide)
    if grep -Fqx -- "$canon_target" "$seen_targets" 2>/dev/null; then
      rm -f -- "$sanitized_manifest" "$seen_targets"
      printf 'error: duplicate target in MANIFEST.sha256: %s\n' "$target_part" >&2
      return 1
    fi
    printf '%s\n' "$canon_target" >> "$seen_targets"

    # Write normalized line with canonicalized target for verifier
    printf '%s  %s\n' "$hash_part" "$canon_target" >> "$sanitized_manifest"
  done < "$manifest_path"

  # Ensure manifest was not empty
  if [ ! -s "$sanitized_manifest" ]; then
    rm -f -- "$sanitized_manifest" "$seen_targets"
    printf 'error: empty MANIFEST.sha256: %s\n' "$manifest_path" >&2
    return 1
  fi

  if command -v sha256sum >/dev/null 2>&1; then
    (cd -- "$bundle_dir" && LC_ALL=C sha256sum -c --strict -- "$sanitized_manifest")
    rc=$?
  elif command -v shasum >/dev/null 2>&1; then
    (cd -- "$bundle_dir" && LC_ALL=C shasum -a 256 -c -- "$sanitized_manifest")
    rc=$?
  else
    rm -f -- "$sanitized_manifest" "$seen_targets"
    printf 'error: no SHA-256 verifier available\n' >&2
    return 1
  fi

  rm -f -- "$sanitized_manifest" "$seen_targets"
  return "$rc"
}

# ---------------------------------------------------------------------------
# Tar entry safety validation (shared policy)
# ---------------------------------------------------------------------------
_ez_tar_entries_are_safe() {
  tar_path="$1"
  listing_file="${2:-}"

  [ -f "$tar_path" ] && [ ! -L "$tar_path" ] || {
    printf 'error: tar payload missing or symlinked: %s\n' "$tar_path" >&2
    return 1
  }

  # List entries; fail if tar cannot list.
  if [ -n "$listing_file" ]; then
    tar -tf "$tar_path" > "$listing_file" || {
      printf 'error: unable to list tar entries: %s\n' "$tar_path" >&2
      return 1
    }
    entries_src="$listing_file"
  else
    entries_src="$(mktemp "${TMPDIR:-/tmp}/ez_tarlist.XXXXXX")"
    tar -tf "$tar_path" > "$entries_src" || {
      rm -f -- "$entries_src"
      printf 'error: unable to list tar entries: %s\n' "$tar_path" >&2
      return 1
    }
  fi

  while IFS= read -r entry || [ -n "$entry" ]; do
    [ -n "$entry" ] || continue
    # Normalize leading ./ for checks but do not allow path escapes
    clean="$entry"
    case "$clean" in
      /*|*'/../'*|../*|*/..|..|*'\'*)
        printf 'error: unsafe tar entry rejected: %s\n' "$entry" >&2
        [ -z "$listing_file" ] && rm -f -- "$entries_src"
        return 1
        ;;
    esac
    # Reject entries whose cleaned form resolves to parent traversal
    # (also catches foo/../../bar)
    case "/$clean/" in
      */../*|*/..)
        printf 'error: unsafe tar entry rejected: %s\n' "$entry" >&2
        [ -z "$listing_file" ] && rm -f -- "$entries_src"
        return 1
        ;;
    esac
  done < "$entries_src"

  [ -z "$listing_file" ] && rm -f -- "$entries_src"
  return 0
}

# ---------------------------------------------------------------------------
# Android Termux / POSIX-compatible restore entry point
# ---------------------------------------------------------------------------
restore_encrypted_bundle() {
  bundle_dir="$1"
  restore_dir="$2"
  base_name="${3:-archive.tar.enc}"
  limit_rate="${4:-}"

  # Resolve scratch directory (TMPDIR > PREFIX/tmp > /tmp)
  scratch_dir="${TMPDIR:-${PREFIX:-/tmp}/tmp}"
  [ -d "$scratch_dir" ] || scratch_dir="/tmp"
  [ -d "$scratch_dir" ] || [ ! -L "$scratch_dir" ] || {
    printf 'error: scratch dir is a symlink: %s\n' "$scratch_dir" >&2
    return 1
  }

  [ -d "$bundle_dir" ] || { printf 'error: missing bundle dir: %s\n' "$bundle_dir" >&2; return 1; }
  [ ! -L "$restore_dir" ] || { printf 'error: symlinked restore dir: %s\n' "$restore_dir" >&2; return 1; }

  mkdir -p -- "$restore_dir"
  chmod 0700 -- "$restore_dir" 2>/dev/null || true

  # 1. Verify integrity manifest before touching secrets or staging buffers
  _ez_verify_manifest_file "$bundle_dir" "$scratch_dir"

  # 2. Reinitialize cleanup state for this invocation
  EZ_RESTORE_CLEANED=0
  EZ_STAGED_ENC="$(mktemp "${scratch_dir}/ez_enc.XXXXXX")"
  EZ_STAGED_TAR="$(mktemp "${scratch_dir}/ez_tar.XXXXXX")"
  EZ_STATUS_PREFIX="$(mktemp "${scratch_dir}/ez_rc.XXXXXX")"
  chmod 0600 -- "$EZ_STAGED_ENC" "$EZ_STAGED_TAR" "$EZ_STATUS_PREFIX"
  trap '_ez_restore_cleanup' EXIT HUP INT TERM

  # 3. Reassemble split parts (if present) or stage single encrypted artifact.
  single_enc="${bundle_dir}/${base_name}"
  if [ -f "$single_enc" ] && [ ! -L "$single_enc" ]; then
    cat -- "$single_enc" > "$EZ_STAGED_ENC"
  else
    parts_found=0
    for part in $(LC_ALL=C printf '%s\n' "${bundle_dir}/${base_name}.part."* 2>/dev/null || true); do
      [ -e "$part" ] || continue
      [ ! -L "$part" ] || { printf 'error: symlinked part: %s\n' "$part" >&2; return 1; }
      cat -- "$part" >> "$EZ_STAGED_ENC"
      parts_found=1
    done
    [ "$parts_found" -eq 1 ] || {
      printf 'error: no archive parts for %s\n' "$base_name" >&2
      return 1
    }
  fi

  # 4. Resolve passphrase into fd 3 and decrypt into staged tar file
  prepare_passphrase_fd3
  run_pv_decrypt_stage "$EZ_STAGED_ENC" "$EZ_STAGED_TAR" "$limit_rate" "$EZ_STATUS_PREFIX"
  exec 3<&- 2>/dev/null || true
  command -v _ez_cleanup_passphrase >/dev/null 2>&1 && _ez_cleanup_passphrase

  [ -s "$EZ_STAGED_TAR" ] || { printf 'error: empty decrypted tar payload\n' >&2; return 1; }

  # 5. Pre-audit tar entries before materializing files in restore_dir
  listing_file="${scratch_dir}/ez_list.$$"
  if ! _ez_tar_entries_are_safe "$EZ_STAGED_TAR" "$listing_file"; then
    rm -f -- "$listing_file"
    return 1
  fi
  rm -f -- "$listing_file"

  # 6. Extract — safe because entries have already been validated
  tar -xf "$EZ_STAGED_TAR" -C "$restore_dir"

  # 7. Scrub staged plaintext tar before normal return
  _ez_restore_cleanup
}
