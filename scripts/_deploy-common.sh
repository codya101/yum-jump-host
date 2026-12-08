#!/usr/bin/env bash
# ---------------------------------------------------------------
# Shared configuration for the atomic release deploy scripts
# (deploy.sh, rollback.sh, setup-atomic-deploy.sh).
#
# Sourced, not executed. Resolves deploy.env, the SSH transport, and
# the remote release layout:
#
#   $DEPLOY_PATH                -> symlink to $REMOTE_ROOT/current
#   $REMOTE_ROOT/current        -> symlink to the live release (swapped atomically)
#   $REMOTE_ROOT/releases/<ts>/ -> immutable release snapshots
#   $REMOTE_ROOT/incoming/<ts>/ -> upload staging (never served)
# ---------------------------------------------------------------

# Run from the repo root regardless of where the caller was invoked.
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ -f "deploy.env" ]]; then
  # shellcheck disable=SC1091
  set -a; source "deploy.env"; set +a
fi

: "${DEPLOY_USER:?set DEPLOY_USER (e.g. in deploy.env)}"
: "${DEPLOY_HOST:?set DEPLOY_HOST (e.g. in deploy.env)}"
: "${DEPLOY_PATH:?set DEPLOY_PATH (absolute path of the web root on the host)}"
DEPLOY_PORT="${DEPLOY_PORT:-22}"

# Strip any trailing slash so the path can be used as a symlink target.
DEPLOY_PATH="${DEPLOY_PATH%/}"

# Where releases live. Defaults to a sibling "deploy" dir next to the web
# root, i.e. /home/<user>/deploy. Override in deploy.env if needed.
DEPLOY_RELEASES_ROOT="${DEPLOY_RELEASES_ROOT:-$(dirname "$DEPLOY_PATH")/deploy}"
REMOTE_ROOT="${DEPLOY_RELEASES_ROOT%/}"
REMOTE_RELEASES="${REMOTE_ROOT}/releases"
REMOTE_INCOMING="${REMOTE_ROOT}/incoming"
REMOTE_CURRENT="${REMOTE_ROOT}/current"

# How many release snapshots to retain for rollback (plus the live one).
KEEP_RELEASES="${KEEP_RELEASES:-5}"

# URL used to verify a release actually serves after the swap.
DEPLOY_VERIFY_URL="${DEPLOY_VERIFY_URL:-https://${DEPLOY_HOST}/}"

# On Windows the only working rsync is cwrsync (cygwin). Its rsync must use
# its OWN bundled cygwin ssh -- native Windows OpenSSH fails with
# "dup() in/out/err failed". Harmless/no-op on Linux and macOS.
CWRSYNC_BIN="${HOME}/scoop/apps/cwrsync/current/bin"
if [[ -x "${CWRSYNC_BIN}/ssh.exe" ]]; then
  PATH="${CWRSYNC_BIN}:${PATH}"
fi

SSH_CMD="ssh -p ${DEPLOY_PORT} -o StrictHostKeyChecking=accept-new"
if [[ -n "${DEPLOY_SSH_KEY:-}" ]]; then
  SSH_CMD="${SSH_CMD} -i ${DEPLOY_SSH_KEY}"
fi

# Run a command on the host.
remote() {
  # shellcheck disable=SC2086
  $SSH_CMD "${DEPLOY_USER}@${DEPLOY_HOST}" "$@"
}

# Atomic symlink swap, as a shell snippet to run on the host.
# ln -sfn is NOT atomic (it unlinks, then re-creates: a request landing in
# that gap gets a 404). Creating a temp symlink and renaming it over the
# target is a single rename(2), which is atomic -- every request sees either
# the old release or the new one, never nothing.
remote_swap_current_to() {
  local target="$1"
  remote "set -e
    test -d '${target}'
    ln -s '${target}' '${REMOTE_CURRENT}.tmp.\$\$'
    mv -T '${REMOTE_CURRENT}.tmp.\$\$' '${REMOTE_CURRENT}'
    readlink '${REMOTE_CURRENT}'"
}

# Fail early with a clear message if the host has not been migrated yet.
require_atomic_layout() {
  local state
  state="$(remote "if [ -L '${DEPLOY_PATH}' ] && [ -L '${REMOTE_CURRENT}' ]; then echo ready; else echo missing; fi")"
  if [[ "$state" != "ready" ]]; then
    echo "error: the host is not set up for atomic deploys yet." >&2
    echo "       run:  npm run deploy:setup" >&2
    exit 1
  fi
}
