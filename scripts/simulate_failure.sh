#!/usr/bin/env bash
# Practical Work 8, step 1: simulate losing the working data store.
#
# Records the failure start time, stops the app, and starts it again on a
# brand-new empty Docker volume. With --destroy it also deletes the old volume,
# which is closer to a real disk loss.
#
# Usage:  ./scripts/simulate_failure.sh [--destroy]
set -euo pipefail
source "$(dirname "$0")/config.sh"

OLD_VOLUME="$(current_volume)"
FAIL_TS="$(now_utc)"
echo "$FAIL_TS" > "$RUN_DIR/failure_start"
echo "failure start:  $FAIL_TS"

docker rm -f "$CONTAINER" >/dev/null
if [ "${1:-}" = "--destroy" ]; then
    docker volume rm "$OLD_VOLUME" >/dev/null
    echo "deleted volume: $OLD_VOLUME"
fi

NEW_VOLUME="invoicedesk-empty-$(date -u +%H%M%S)"
docker volume create "$NEW_VOLUME" >/dev/null
start_app_on_volume "$NEW_VOLUME"
echo "the app is now running on an empty data store ($NEW_VOLUME)"
