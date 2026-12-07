# InvoiceDesk: backup and recovery (Practical Works 7-8)

Backup and recovery experiment for InvoiceDesk, the multi-tenant invoicing SaaS from Practical Works 5-6 (https://github.com/alkouny2001/invoicedesk). The app code is copied here unchanged, so this repo runs on its own.

Student: Alkouny Ali, group N4250c. The full report is in `docs/pw7-8-report.pdf`.

## The app in short

FastAPI + SQLite in one Docker container. Two test tenants:

| Tenant | Plan | Token |
|---|---|---|
| Acme Design Studio | Free, 3 invoices per month | `tok_tenantA_acme_test` |
| Birch Plumbing Ltd | Pro, 10 invoices per month | `tok_tenantB_birch_test` |

Every request needs `Authorization: Bearer <token>`. The records in this experiment are invoices (`POST /invoices`, `GET /invoices`, `GET /invoices/{id}`).

## Where the data lives

Everything is in one SQLite file, `/data/invoicedesk.db`, on the Docker volume mounted at `/data`. Tenants, API tokens, plans, clients, invoices and invoice items are all tables in that file. There is no separate file storage, so backing up the database is enough to bring the service back.

## Scripts

| Script | What it does |
|---|---|
| `scripts/backup.sh` | Online backup with SQLite's backup API inside the running container, copied out to `backups/` on the host. Writes `<file>.meta.json` with the snapshot time, SHA-256, integrity check and row counts. |
| `scripts/simulate_failure.sh` | Saves the failure start time, removes the container and starts the app on a new empty volume. `--destroy` also deletes the old volume. |
| `scripts/restore.sh [file]` | Checks the backup's SHA-256, creates a clean volume, copies the backup into it, runs `PRAGMA integrity_check`, starts the app and waits for `/health`. Uses the latest backup if no file is given. |
| `scripts/records.py` | Creates the test invoices through the API, lists them, verifies them after recovery and prints the timings. Standard library only. |
| `scripts/db_status.sh` | Row counts straight from the database the container is using. |
| `scripts/backup.cron.example` | Cron line for a backup every 15 minutes. |

`backups/` is on the host disk, outside every Docker volume, so losing the volume does not touch it. In a real deployment that folder should be on another machine or in object storage.

All scripts read `scripts/config.sh`. The app is started with `RUN_ARGS` (default `-p 8000:8000`). Backups go to `BACKUP_DIR` (default `./backups`).

## Reproducing the experiment

Needs Docker, bash, curl and Python 3. Start from a clean state:

```bash
docker rm -f invoicedesk; docker volume rm invoicedesk-data; rm -rf backups run
docker build -t invoicedesk .
docker run -d --name invoicedesk -p 8000:8000 -v invoicedesk-data:/data invoicedesk
docker exec invoicedesk python -m app.seed
```

Practical Work 7:

```bash
python3 scripts/records.py create-before   # 5 invoices: 2 for Acme, 3 for Birch
python3 scripts/records.py list
./scripts/backup.sh                        # prints the snapshot time
python3 scripts/records.py create-after    # 2 more invoices, after the backup
python3 scripts/records.py list            # shows all 7
```

Practical Work 8:

```bash
./scripts/simulate_failure.sh              # failure start time saved to run/failure_start
python3 scripts/records.py list            # 401 for both tenants, nothing left
./scripts/db_status.sh                     # 0 rows in every table
./scripts/restore.sh                       # restore latest backup into a clean volume
python3 scripts/records.py verify          # 5 match, 2 absent, new record written and read back
python3 scripts/records.py times           # recovery time, data loss window, records lost
```

`verify` compares every field of the five original invoices (id, client, number, status, due date, total, created_at and line items) with what was saved in `run/records_before.json` when they were created. It checks that the two later invoices are gone before it writes the new one, because the new invoice gets id 6 again.

For the demonstration, `./scripts/restore.sh` can be run again at any time. It always restores into a new empty volume.

## Results of my run

| | |
|---|---|
| Snapshot time | 2026-12-07T08:41:09.029Z |
| Failure start | 2026-12-07T08:43:32.561Z |
| Read and write verified | 2026-12-07T08:43:39.500Z |
| Recovery time | 6.9 s |
| Potential data loss window | 143.5 s |
| Records lost | 2 (invoices 6 and 7) |
| Proposed RTO / RPO | 30 min / 15 min, both met |

Terminal output of every step is in `evidence/`.

## Layout

```
app/          InvoiceDesk (same code as Practical Works 5-6)
scripts/      backup, failure, restore and verification scripts
evidence/     terminal output and JSON from the run
docs/         pw7-8-report.pdf
Dockerfile
requirements.txt
```
