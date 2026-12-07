#!/usr/bin/env bash
# Practical Work 8, step 2: restore from a backup into a clean data store.
#
# 1. Checks the backup file against the SHA-256 in its .meta.json.
# 2. Stops the app and creates a new, empty volume.
# 3. Copies the backup into that volume as /data/invoicedesk.db using a
#    throwaway container from the same image, and runs an integrity check.
# 4. Starts the app on the restored volume and waits for /health.
#
# Usage:  ./scripts/restore.sh [path/to/backup.db]     (default: latest backup)
set -euo pipefail
source "$(dirname "$0")/config.sh"

BACKUP="${1:-$(cat "$BACKUP_DIR/LATEST")}"
BACKUP="$(cd "$(dirname "$BACKUP")" && pwd)/$(basename "$BACKUP")"
[ -f "$BACKUP" ] || { echo "backup not found: $BACKUP" >&2; exit 1; }
echo "restoring from: $BACKUP"

# 1. checksum
python3 - "$BACKUP" <<'EOF'
import hashlib, json, sys
p = sys.argv[1]
meta = json.load(open(p + ".meta.json"))
sha = hashlib.sha256(open(p, "rb").read()).hexdigest()
if sha != meta["sha256"]:
    sys.exit("checksum mismatch, backup is damaged")
print("checksum ok, snapshot taken at", meta["snapshot_utc"])
EOF

# 2. clean volume
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
NEW_VOLUME="invoicedesk-restored-$(date -u +%H%M%S)"
docker volume create "$NEW_VOLUME" >/dev/null
echo "created clean volume: $NEW_VOLUME"

# 3. copy the backup in and check it
docker run --rm -v "$NEW_VOLUME":/data -v "$(dirname "$BACKUP")":/backup:ro "$IMAGE" \
    python -c "
import shutil, sqlite3
shutil.copyfile('/backup/$(basename "$BACKUP")', '/data/invoicedesk.db')
c = sqlite3.connect('/data/invoicedesk.db')
print('integrity:', c.execute('PRAGMA integrity_check').fetchone()[0])
print('invoices in restored db:', c.execute('SELECT COUNT(*) FROM invoices').fetchone()[0])
"

# 4. start the app on it
start_app_on_volume "$NEW_VOLUME"
echo "restore finished at $(now_utc)"
