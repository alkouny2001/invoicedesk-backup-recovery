#!/usr/bin/env bash
# Practical Work 7: online backup of the InvoiceDesk SQLite database.
#
# What it does
#   1. Inside the running container, uses SQLite's backup API to copy
#      /data/invoicedesk.db to /tmp (a consistent snapshot, the app keeps running).
#   2. Copies that snapshot out of the container into $BACKUP_DIR on the host.
#   3. Checks the copy (PRAGMA integrity_check) and writes a .meta file with the
#      snapshot timestamp, SHA-256 and row counts.
#
# The database is the only data store: tenants, tokens, clients, invoices and
# invoice items are all in it. There is no separate file storage.
#
# Usage:  ./scripts/backup.sh
set -euo pipefail
source "$(dirname "$0")/config.sh"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
NAME="invoicedesk-$STAMP.db"
TMP_IN_CONTAINER="/tmp/$NAME"

# Step 1: snapshot inside the container. The snapshot time is taken right
# before the backup API call and printed so we can store it.
SNAPSHOT_TS="$(docker exec "$CONTAINER" python -c "
import sqlite3, datetime
ts = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00','Z')
src = sqlite3.connect('/data/invoicedesk.db')
dst = sqlite3.connect('$TMP_IN_CONTAINER')
src.backup(dst)
dst.close(); src.close()
print(ts)
")"

# Step 2: copy it out to the host and remove the temp file in the container.
docker cp "$CONTAINER:$TMP_IN_CONTAINER" "$BACKUP_DIR/$NAME" >/dev/null
docker exec "$CONTAINER" python -c "import os; os.remove('$TMP_IN_CONTAINER')"

# Step 3: verify and describe the backup (runs on the host, stdlib only).
python3 - "$BACKUP_DIR/$NAME" "$SNAPSHOT_TS" <<'EOF'
import hashlib, json, sqlite3, sys
path, ts = sys.argv[1], sys.argv[2]
conn = sqlite3.connect(path)
ok = conn.execute("PRAGMA integrity_check").fetchone()[0]
counts = {t: conn.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0]
          for t in ("tenants", "clients", "invoices", "invoice_items")}
invoices = [r[0] for r in conn.execute("SELECT number || ' (tenant ' || tenant_id || ')' FROM invoices ORDER BY id")]
conn.close()
sha = hashlib.sha256(open(path, "rb").read()).hexdigest()
meta = {"file": path.split("/")[-1], "snapshot_utc": ts, "sha256": sha,
        "integrity_check": ok, "row_counts": counts, "invoices": invoices}
json.dump(meta, open(path + ".meta.json", "w"), indent=2)
if ok != "ok":
    sys.exit("integrity check failed: " + ok)
print(json.dumps(meta, indent=2))
EOF

echo "$BACKUP_DIR/$NAME" > "$BACKUP_DIR/LATEST"
echo "backup written: $BACKUP_DIR/$NAME"
echo "snapshot time:  $SNAPSHOT_TS"
