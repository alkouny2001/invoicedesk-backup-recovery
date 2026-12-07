#!/usr/bin/env bash
# Show what is physically in the data store the app is using right now.
set -euo pipefail
source "$(dirname "$0")/config.sh"
echo "container volume: $(current_volume)"
docker exec "$CONTAINER" python -c "
import os, sqlite3
p = '/data/invoicedesk.db'
print('db file size:', os.path.getsize(p), 'bytes')
c = sqlite3.connect(p)
for t in ('tenants', 'api_tokens', 'clients', 'invoices', 'invoice_items'):
    print(f'{t:<14}', c.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0], 'rows')
"
