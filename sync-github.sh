#!/usr/bin/env bash
set -Eeuo pipefail

REMOTE="${REMOTE:-origin}"
COMMIT_MESSAGE="${1:-}"

if [[ -z "$COMMIT_MESSAGE" ]]; then
  printf 'Usage: %s "commit message"\n' "$0" >&2
  exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

if ! git rev-parse --show-toplevel >/dev/null 2>&1; then
  printf 'error: this script must be run inside a Git repository\n' >&2
  exit 1
fi

if [[ -z "$(git status --porcelain)" ]]; then
  printf 'Nothing to stage; working tree is clean.\n'
  exit 0
fi

branch="$(git symbolic-ref --quiet --short HEAD)" || {
  printf 'error: detached HEAD; check out a branch before running this script\n' >&2
  exit 1
}

remote_url="$(git remote get-url "$REMOTE" 2>/dev/null)" || {
  printf 'error: Git remote "%s" is not configured\n' "$REMOTE" >&2
  printf 'Add it with: git remote add %s <GitHub-repository-URL>\n' "$REMOTE" >&2
  exit 1
}

case "$remote_url" in
  https://github.com/bilbywilby/*|git@github.com:bilbywilby/*)
    ;;
  *)
    printf 'error: remote "%s" does not point to a GitHub repo owned by bilbywilby\n' "$REMOTE" >&2
    printf 'Current remote: %s\n' "$remote_url" >&2
    exit 1
    ;;
esac

git add -A

if git diff --cached --quiet; then
  printf 'No staged changes to commit.\n'
  exit 0
fi

# Stop for common secret/private-key filename patterns unless explicitly overridden.
if [[ "${ALLOW_SENSITIVE:-0}" != "1" ]]; then
  while IFS= read -r -d '' path; do
    case "$path" in
      .env|.env.*|*.pem|*.key|*credentials*|*secret*)
        printf 'error: sensitive-looking staged path: %s\n' "$path" >&2
        printf 'Review it; if it is safe to publish, rerun with ALLOW_SENSITIVE=1.\n' >&2
        exit 1
        ;;
    esac
  done < <(git diff --cached --name-only -z)
fi

git diff --cached --check

printf '\nStaged changes:\n'
git status --short
printf '\nCommit message: %s\n' "$COMMIT_MESSAGE"
printf 'Push target: %s %s\n' "$remote_url" "$branch"
printf '\nReview the staged changes above before continuing.\n'
read -r -p 'Commit and push these changes? [y/N] ' answer
case "$answer" in
  y|Y|yes|YES)
    ;;
  *)
    printf 'Cancelled. Changes remain staged.\n'
    exit 0
    ;;
esac

git commit -m "$COMMIT_MESSAGE"
git push --set-upstream "$REMOTE" "$branch"

printf '\nCommit pushed successfully.\n'