#!/usr/bin/env bash
# ---------------------------------------------------------------
# ONE-TIME migration: convert the live web root from a plain directory
# (rsynced in place) into a symlink that points at an immutable release.
#
#   npm run deploy:setup
#
# Before:  /home/<user>/site.com/            <- real dir, rsynced in place
# After:   /home/<user>/site.com    -> deploy/current
#          /home/<user>/deploy/current -> deploy/releases/<ts>
#
# The CURRENT live site is snapshotted into the first release (hardlinked,
# so it costs no extra disk), which means it is immediately available as a
# rollback target. The original directory is kept as a .pre-atomic-<ts>
# backup; if the swap does not serve, this script restores it automatically.
#
# Safe to re-run: if the web root is already a symlink it exits cleanly.
# ---------------------------------------------------------------

set -euo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/_deploy-common.sh"

TS="$(date +%Y%m%d-%H%M%S)"
FIRST_RELEASE="${REMOTE_RELEASES}/${TS}-preexisting"
BACKUP="${DEPLOY_PATH}.pre-atomic-${TS}"

echo "==> host:     ${DEPLOY_USER}@${DEPLOY_HOST} (port ${DEPLOY_PORT})"
echo "==> web root: ${DEPLOY_PATH}"
echo "==> releases: ${REMOTE_RELEASES}"

# --- Already migrated? ------------------------------------------------
if [[ "$(remote "if [ -L '${DEPLOY_PATH}' ]; then echo yes; else echo no; fi")" == "yes" ]]; then
  echo "==> ${DEPLOY_PATH} is already a symlink -- already set up."
  remote "ls -ld '${DEPLOY_PATH}' '${REMOTE_CURRENT}' 2>/dev/null || true"
  exit 0
fi

# --- Snapshot the live site into the first release --------------------
# --link-dest hardlinks every file to the original, so this snapshot is
# effectively instant and adds ~no disk usage. .dh-diag is DreamHost's
# root-owned diagnostics symlink and is never ours to copy.
echo "==> snapshotting the current live site into ${FIRST_RELEASE}"
remote "set -e
  mkdir -p '${REMOTE_RELEASES}' '${REMOTE_INCOMING}'
  mkdir -p '${FIRST_RELEASE}'
  rsync -rlpt --exclude='.dh-diag' --link-dest='${DEPLOY_PATH}/' '${DEPLOY_PATH}/' '${FIRST_RELEASE}/'
  test -f '${FIRST_RELEASE}/index.html'
  echo '    snapshot files:' \$(find '${FIRST_RELEASE}' -type f | wc -l)"

# --- Point current at it ----------------------------------------------
echo "==> pointing current -> ${FIRST_RELEASE}"
remote_swap_current_to "${FIRST_RELEASE}" >/dev/null

# --- The cutover ------------------------------------------------------
# Two steps (rename the dir away, then create the symlink), so there is a
# sub-second window here. This is the only non-atomic moment in the whole
# scheme, and it happens exactly once -- every deploy afterwards is atomic.
echo "==> cutting over: ${DEPLOY_PATH} -> ${REMOTE_CURRENT}"
echo "    (original kept at ${BACKUP})"
remote "set -e
  mv -T '${DEPLOY_PATH}' '${BACKUP}'
  ln -s '${REMOTE_CURRENT}' '${DEPLOY_PATH}'
  ls -ld '${DEPLOY_PATH}'"

# --- Verify, and undo it all if the site does not serve ---------------
echo "==> verifying ${DEPLOY_VERIFY_URL}"
if curl -fsS -o /dev/null --max-time 30 "${DEPLOY_VERIFY_URL}"; then
  echo "==> OK: the site serves through the symlink."
  echo "==> done. Deploys are now atomic; use 'npm run deploy'."
  echo "    The backup ${BACKUP} can be deleted once you're happy."
else
  echo "error: the site did NOT serve after the cutover -- restoring the original." >&2
  remote "set -e
    rm -f '${DEPLOY_PATH}'
    mv -T '${BACKUP}' '${DEPLOY_PATH}'
    ls -ld '${DEPLOY_PATH}'" || {
      echo "FATAL: automatic restore failed. Restore by hand on the host:" >&2
      echo "  rm -f '${DEPLOY_PATH}' && mv -T '${BACKUP}' '${DEPLOY_PATH}'" >&2
      exit 2
    }
  echo "==> original restored; the site is back to the pre-migration state." >&2
  exit 1
fi
