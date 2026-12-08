#!/usr/bin/env bash
# ---------------------------------------------------------------
# Roll the live site back to an earlier release snapshot.
#
#   npm run releases            # list snapshots, marking the live one
#   npm run rollback            # roll back one release (the previous one)
#   npm run rollback -- 20261208-143000   # roll back to a specific release
#
# A rollback is the same single atomic rename(2) as a deploy: it re-points
# deploy/current at an existing release. Nothing is uploaded, rebuilt or
# copied, so it takes effect in milliseconds with no downtime.
# ---------------------------------------------------------------

set -euo pipefail

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/_deploy-common.sh"

require_atomic_layout

TARGET=""
LIST_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --list|-l) LIST_ONLY=1 ;;
    -*) echo "error: unknown option: $arg" >&2; exit 1 ;;
    *) TARGET="$arg" ;;
  esac
done

LIVE="$(remote "basename \$(readlink '${REMOTE_CURRENT}')")"

if [[ "$LIST_ONLY" == "1" ]]; then
  echo "==> releases on ${DEPLOY_HOST} (newest first; * = live)"
  remote "cd '${REMOTE_RELEASES}' && ls -1 | sort -r | while read -r r; do
      if [ \"\$r\" = '${LIVE}' ]; then mark='*'; else mark=' '; fi
      printf '  %s %-28s %s\n' \"\$mark\" \"\$r\" \"\$(du -sh \"\$r\" 2>/dev/null | cut -f1)\"
    done"
  echo
  echo "    (each size is that release's total content. Files unchanged between"
  echo "     releases are hardlinked, so real disk use is far less than the sum.)"
  exit 0
fi

if [[ -z "$TARGET" ]]; then
  # The release deployed immediately before the live one.
  TARGET="$(remote "cd '${REMOTE_RELEASES}' && ls -1 | sort -r | awk -v l='${LIVE}' 'f{print; exit} \$0==l{f=1}'")"
  if [[ -z "$TARGET" ]]; then
    echo "error: no release older than the live one (${LIVE}) to roll back to." >&2
    echo "       run 'npm run releases' to see what exists." >&2
    exit 1
  fi
fi

if [[ "$TARGET" == "$LIVE" ]]; then
  echo "==> ${TARGET} is already live; nothing to do."
  exit 0
fi

if [[ "$(remote "if [ -d '${REMOTE_RELEASES}/${TARGET}' ]; then echo yes; else echo no; fi")" != "yes" ]]; then
  echo "error: no such release: ${TARGET}" >&2
  echo "       run 'npm run releases' to see what exists." >&2
  exit 1
fi

echo "==> live now:      ${LIVE}"
echo "==> rolling back to: ${TARGET}"
remote_swap_current_to "${REMOTE_RELEASES}/${TARGET}" >/dev/null

echo "==> verifying ${DEPLOY_VERIFY_URL}"
if curl -fsS -o /dev/null --max-time 30 "${DEPLOY_VERIFY_URL}"; then
  echo "==> done. ${TARGET} is live."
  echo "    To go back the other way: npm run rollback -- ${LIVE}"
else
  echo "error: ${TARGET} does not serve; restoring ${LIVE}." >&2
  remote_swap_current_to "${REMOTE_RELEASES}/${LIVE}" >/dev/null
  echo "==> restored ${LIVE}." >&2
  exit 1
fi
