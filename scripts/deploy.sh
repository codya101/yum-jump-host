#!/usr/bin/env bash
# ---------------------------------------------------------------
# Atomic, zero-downtime deploy of dist/ with rollback snapshots.
#
#   npm run deploy          # build + deploy
#   npm run deploy:dry      # build + show what would upload, change nothing
#
# How it stays atomic:
#   1. Upload into deploy/incoming/<ts>/  -- a staging dir that is never
#      served, so a half-finished upload can never be seen by a visitor.
#      Unchanged files are hardlinked from the previous release via
#      --link-dest, so an upload only costs the bytes that changed.
#   2. Rename it to deploy/releases/<ts>/ once the upload fully succeeded.
#   3. Flip deploy/current to the new release with a single rename(2).
#      Every in-flight request is served entirely by the old release or
#      entirely by the new one -- there is no mixed state and no gap.
#   4. Verify the new release actually answers over HTTPS, including the
#      content-hashed JS bundle, and roll back automatically if it does not.
#   5. Prune old releases, keeping KEEP_RELEASES (default 5) for rollback.
#
# Nothing is ever deleted from a directory that is currently being served,
# which is what made the old in-place `rsync --delete` risky.
# ---------------------------------------------------------------

set -euo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/_deploy-common.sh"

DRY_RUN="${DRY_RUN:-0}"
for arg in "$@"; do
  case "$arg" in
    --dry-run|-n) DRY_RUN=1 ;;
  esac
done

DIST_DIR="dist"
if [[ ! -d "$DIST_DIR" ]]; then
  echo "error: $DIST_DIR/ not found. Run 'npm run build' first." >&2
  exit 1
fi

require_atomic_layout

TS="$(date +%Y%m%d-%H%M%S)"
NEW_RELEASE="${REMOTE_RELEASES}/${TS}"
STAGING="${REMOTE_INCOMING}/${TS}"

PREV_RELEASE="$(remote "readlink '${REMOTE_CURRENT}' 2>/dev/null || true")"

echo "==> host:         ${DEPLOY_USER}@${DEPLOY_HOST} (port ${DEPLOY_PORT})"
echo "==> live release: ${PREV_RELEASE:-<none>}"
echo "==> new release:  ${NEW_RELEASE}"
[[ "$DRY_RUN" == "1" ]] && echo "==> DRY_RUN=1: nothing will change."

# -rltpz + --chmod, not -a: --chmod overrides the (wrong, 0700) perms that
# files copied from Windows/cygwin would otherwise get -- forcing dirs 755,
# files 644 so the web server can read them (otherwise 403).
# No --delete: each release is built from scratch, so there is nothing stale
# to remove, and we never mutate a directory that is being served.
RSYNC_OPTS=(-rltpz --chmod=D755,F644 --human-readable --itemize-changes)
RSYNC_OPTS+=(--exclude='.dh-diag')
for ex in ${DEPLOY_EXCLUDES:-}; do
  RSYNC_OPTS+=(--exclude="${ex}")
done
# Hardlink everything unchanged since the live release: a deploy that only
# touches index.html transfers (and stores) just index.html.
if [[ -n "$PREV_RELEASE" ]]; then
  RSYNC_OPTS+=(--link-dest="${PREV_RELEASE}/")
fi
[[ "$DRY_RUN" == "1" ]] && RSYNC_OPTS+=(--dry-run)

remote "mkdir -p '${STAGING}'"

echo "==> uploading to staging: ${STAGING}"
# Git Bash/MSYS rewrites arguments that look like absolute POSIX paths into
# Windows paths (/home/x -> C:/Program Files/Git/home/x). That silently broke
# --link-dest: rsync could not find the previous release, so it copied every
# file instead of hardlinking. Disabling the conversion for this one command
# is a no-op on Linux and macOS.
MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1 rsync "${RSYNC_OPTS[@]}" -e "${SSH_CMD}" "${DIST_DIR}/" "${DEPLOY_USER}@${DEPLOY_HOST}:${STAGING}/"

if [[ "$DRY_RUN" == "1" ]]; then
  remote "rmdir '${STAGING}' 2>/dev/null || true"
  echo "==> dry run complete; no release was created and nothing was swapped."
  exit 0
fi

# Refuse to publish an upload that is obviously incomplete.
echo "==> validating staged release"
remote "set -e
  test -f '${STAGING}/index.html'
  test -d '${STAGING}/assets'
  echo '    files:' \$(find '${STAGING}' -type f | wc -l) '  apparent size:' \$(du -sh '${STAGING}' | cut -f1)"

# Rename staging -> releases. Atomic, and it means a release directory only
# ever exists in its complete form.
echo "==> promoting staging to a release"
remote "mv -T '${STAGING}' '${NEW_RELEASE}'"

echo "==> swapping current -> ${NEW_RELEASE}"
remote_swap_current_to "${NEW_RELEASE}" >/dev/null

# --- Verify the new release really is live ----------------------------
# The JS bundle name is content-hashed, so fetching the one from THIS build
# proves the new release is being served (not a cached or stale one).
NEW_ASSET="$(grep -o '/assets/index-[A-Za-z0-9_-]*\.js' "${DIST_DIR}/index.html" | head -1 || true)"
echo "==> verifying ${DEPLOY_VERIFY_URL}${NEW_ASSET:+ and ${NEW_ASSET}}"

verify_ok=1
curl -fsS -o /dev/null --max-time 30 "${DEPLOY_VERIFY_URL}" || verify_ok=0
if [[ -n "$NEW_ASSET" && "$verify_ok" == "1" ]]; then
  curl -fsS -o /dev/null --max-time 30 "https://${DEPLOY_HOST}${NEW_ASSET}" || verify_ok=0
fi

if [[ "$verify_ok" != "1" ]]; then
  echo "error: the new release did not verify." >&2
  if [[ -n "$PREV_RELEASE" ]]; then
    echo "==> rolling back to ${PREV_RELEASE}" >&2
    remote_swap_current_to "${PREV_RELEASE}" >/dev/null
    echo "==> rolled back; the previous release is live again." >&2
    echo "    The bad release is kept at ${NEW_RELEASE} for inspection." >&2
  else
    echo "       no previous release to roll back to." >&2
  fi
  exit 1
fi
echo "==> verified: the new release is live."

# --- Prune old snapshots ---------------------------------------------
echo "==> pruning old releases (keeping ${KEEP_RELEASES})"
remote "set -e
  cd '${REMOTE_RELEASES}'
  live=\$(basename \$(readlink '${REMOTE_CURRENT}'))
  # Newest first; always keep the live release regardless of position.
  ls -1 | sort -r | grep -v \"^\${live}\$\" | tail -n +${KEEP_RELEASES} | while read -r old; do
    echo \"    removing \$old\"
    rm -rf -- \"\$old\"
  done
  echo '    releases now:' \$(ls -1 | wc -l)
  echo '    disk used by all releases:' \$(du -sh --exclude='.dh-diag' '${REMOTE_RELEASES}' | cut -f1)
  rmdir '${REMOTE_INCOMING}'/* 2>/dev/null || true"

echo "==> done. Live release: ${TS}"
