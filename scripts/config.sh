# Shared settings for the backup and recovery scripts.
# Override any of them from the shell, e.g.  BACKUP_DIR=/mnt/usb/backups ./scripts/backup.sh

IMAGE="${IMAGE:-invoicedesk}"
CONTAINER="${CONTAINER:-invoicedesk}"
BASE_URL="${BASE_URL:-http://localhost:8000}"

# How the app container is started. Default publishes port 8000.
RUN_ARGS="${RUN_ARGS:--p 8000:8000}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Backups live on the host, outside every Docker volume, so losing the
# volume does not lose the backup.
BACKUP_DIR="${BACKUP_DIR:-$ROOT_DIR/backups}"

# Small state files for the experiment (current volume, timestamps).
RUN_DIR="${RUN_DIR:-$ROOT_DIR/run}"

mkdir -p "$BACKUP_DIR" "$RUN_DIR"

current_volume() {
    if [ -f "$RUN_DIR/volume" ]; then cat "$RUN_DIR/volume"; else echo "invoicedesk-data"; fi
}

now_utc() {
    date -u +"%Y-%m-%dT%H:%M:%S.%3NZ"
}

start_app_on_volume() {
    # $1 = volume name
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    # shellcheck disable=SC2086
    docker run -d --name "$CONTAINER" $RUN_ARGS -v "$1":/data "$IMAGE" >/dev/null
    echo "$1" > "$RUN_DIR/volume"
    for _ in $(seq 1 60); do
        if curl -fsS "$BASE_URL/health" >/dev/null 2>&1; then
            echo "app is up on volume $1"
            return 0
        fi
        sleep 0.5
    done
    echo "app did not become healthy" >&2
    docker logs "$CONTAINER" | tail -20 >&2
    return 1
}
