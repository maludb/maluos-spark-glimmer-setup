#!/usr/bin/env bash
# Stop the Muse Glimmer 1.5 model server. It stays stopped, also after a reboot, until start.sh is run again.
# Clients get 503 from the public API while it is stopped. Check first that nobody is in the middle of a job.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need_docker
if dk inspect "$CONTAINER" >/dev/null 2>&1; then
  dk stop "$CONTAINER" >/dev/null && echo "stopped $CONTAINER"
  dk rm "$CONTAINER" >/dev/null 2>&1
else
  echo "$CONTAINER is not running"
fi
exit 0
