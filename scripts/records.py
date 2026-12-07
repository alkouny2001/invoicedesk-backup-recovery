"""Create, list and verify test records for the backup/recovery experiment.

Uses only the public HTTP API and the Python standard library.

  python3 scripts/records.py create-before   # PW7 step 2: five records, saved to run/records_before.json
  python3 scripts/records.py create-after    # PW7 step 4: two more, saved to run/records_after.json
  python3 scripts/records.py list            # show every invoice of both tenants
  python3 scripts/records.py verify          # PW8 step 3: compare, check absent ones, write + read a new one
  python3 scripts/records.py times           # PW8 step 4: recovery time and data loss window
"""
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

BASE = os.environ.get("BASE_URL", "http://localhost:8000")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUN = os.environ.get("RUN_DIR", os.path.join(ROOT, "run"))
BACKUPS = os.environ.get("BACKUP_DIR", os.path.join(ROOT, "backups"))
os.makedirs(RUN, exist_ok=True)

TENANTS = {
    "A": ("Acme Design Studio", "tok_tenantA_acme_test"),
    "B": ("Birch Plumbing Ltd", "tok_tenantB_birch_test"),
}

# five records before the backup, two after
BEFORE = [
    ("A", "Northwind Cafe", "2026-12-20", [("Logo redesign", 1, 45000)]),
    ("B", "Harbor Apartments", "2026-12-18", [("Boiler service", 1, 12000), ("Pressure valve", 2, 3500)]),
    ("A", "Lumen Books", "2026-12-22", [("Book cover, 3 drafts", 1, 30000)]),
    ("B", "Greenleaf School", "2026-12-28", [("Leak repair, gym showers", 1, 26000)]),
    ("B", "Harbor Apartments", "2027-01-05", [("Radiator replacement", 3, 18000)]),
]
AFTER = [
    ("A", "Northwind Cafe", "2027-01-10", [("Menu board design", 1, 22000)]),
    ("B", "Greenleaf School", "2027-01-12", [("Water heater install", 1, 54000)]),
]
NEW_AFTER_RECOVERY = ("B", "Harbor Apartments", "2027-01-20", [("Post-recovery test: tap fitting", 1, 4200)])

COMPARE_FIELDS = ("id", "client_id", "number", "status", "due_date", "total_cents", "created_at", "items")


def now():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def call(method, path, tenant, body=None):
    req = urllib.request.Request(BASE + path, method=method)
    req.add_header("Authorization", "Bearer " + TENANTS[tenant][1])
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, data) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null")


def client_id(tenant, name):
    status, clients = call("GET", "/clients", tenant)
    if status != 200:
        sys.exit(f"cannot list clients for tenant {tenant}: {status} {clients}")
    return next(c["id"] for c in clients if c["name"] == name)


def create(specs, outfile):
    saved = []
    for tenant, client, due, items in specs:
        body = {"client_id": client_id(tenant, client), "due_date": due,
                "items": [{"description": d, "quantity": q, "unit_price_cents": p} for d, q, p in items]}
        status, inv = call("POST", "/invoices", tenant, body)
        print(f"POST /invoices as tenant {tenant} -> {status}  id={inv.get('id')} {inv.get('number')} "
              f"client={client} total={inv.get('total_cents')}")
        if status != 201:
            sys.exit(inv)
        inv["tenant"] = tenant
        inv["client"] = client
        saved.append(inv)
    json.dump(saved, open(os.path.join(RUN, outfile), "w"), indent=2)
    print(f"saved {len(saved)} records to run/{outfile}")


def list_all():
    total = 0
    print(f"{'tenant':<20} {'id':>3}  {'number':<9} {'status':<6} {'due':<10} {'total':>9}  created_at")
    for t, (name, _) in TENANTS.items():
        status, rows = call("GET", "/invoices", t)
        if status != 200:
            print(f"{name:<20} GET /invoices -> HTTP {status} {rows}")
            continue
        if not rows:
            print(f"{name:<20} (no invoices)")
        for r in rows:
            total += 1
            print(f"{name:<20} {r['id']:>3}  {r['number']:<9} {r['status']:<6} {r['due_date']:<10} "
                  f"{r['total_cents'] / 100:>9.2f}  {r['created_at']}")
    print(f"total invoices visible through the API: {total}")
    return total


def strip(inv):
    return {k: inv[k] for k in COMPARE_FIELDS}


def verify():
    before = json.load(open(os.path.join(RUN, "records_before.json")))
    after = json.load(open(os.path.join(RUN, "records_after.json")))
    ok = True

    print("1) the five records created before the backup")
    for inv in before:
        status, cur = call("GET", f"/invoices/{inv['id']}", inv["tenant"])
        same = status == 200 and strip(cur) == strip(inv)
        ok &= same
        print(f"   tenant {inv['tenant']} id={inv['id']} {inv['number']}: HTTP {status}, "
              f"content {'matches' if same else 'DIFFERS'}")

    print("2) the two records created after the backup")
    for inv in after:
        status, _ = call("GET", f"/invoices/{inv['id']}", inv["tenant"])
        _, rows = call("GET", "/invoices", inv["tenant"])
        in_list = any(r["created_at"] == inv["created_at"] for r in rows)
        absent = status == 404 and not in_list
        ok &= absent
        print(f"   tenant {inv['tenant']} id={inv['id']} {inv['number']} (created {inv['created_at']}): "
              f"HTTP {status}, {'absent' if absent else 'STILL PRESENT'}")

    print("3) write a new record and read it back")
    tenant, client, due, items = NEW_AFTER_RECOVERY
    body = {"client_id": client_id(tenant, client), "due_date": due,
            "items": [{"description": d, "quantity": q, "unit_price_cents": p} for d, q, p in items]}
    s1, new = call("POST", "/invoices", tenant, body)
    s2, back = call("GET", f"/invoices/{new.get('id')}", tenant)
    rw = s1 == 201 and s2 == 200 and back == new
    ok &= rw
    print(f"   POST /invoices -> {s1} id={new.get('id')} {new.get('number')}; GET -> {s2}, "
          f"{'same content' if rw else 'MISMATCH'}")
    print("   " + json.dumps(back))

    ts = now()
    if ok:
        open(os.path.join(RUN, "verified_at"), "w").write(ts)
    print(f"verification {'PASSED' if ok else 'FAILED'} at {ts}")
    sys.exit(0 if ok else 1)


def parse(ts):
    return datetime.fromisoformat(ts.strip().replace("Z", "+00:00"))


def fmt(seconds):
    m, s = divmod(seconds, 60)
    return f"{int(m)} min {s:.1f} s ({seconds:.1f} s)"


def times():
    latest = open(os.path.join(BACKUPS, "LATEST")).read().strip()
    meta = json.load(open(latest + ".meta.json"))
    snap = parse(meta["snapshot_utc"])
    fail = parse(open(os.path.join(RUN, "failure_start")).read())
    done = parse(open(os.path.join(RUN, "verified_at")).read())
    after = json.load(open(os.path.join(RUN, "records_after.json")))
    res = {
        "snapshot_utc": meta["snapshot_utc"],
        "failure_start_utc": fail.isoformat(),
        "verified_utc": done.isoformat(),
        "recovery_time_s": round((done - fail).total_seconds(), 1),
        "data_loss_window_s": round((fail - snap).total_seconds(), 1),
        "records_lost": len(after),
    }
    json.dump(res, open(os.path.join(RUN, "results.json"), "w"), indent=2)
    print(f"snapshot (restored):      {meta['snapshot_utc']}")
    print(f"failure started:          {res['failure_start_utc']}")
    print(f"read + write verified:    {res['verified_utc']}")
    print(f"recovery time:            {fmt(res['recovery_time_s'])}")
    print(f"potential data loss:      {fmt(res['data_loss_window_s'])}")
    print(f"records actually lost:    {res['records_lost']}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "create-before":
        create(BEFORE, "records_before.json")
    elif cmd == "create-after":
        create(AFTER, "records_after.json")
    elif cmd == "list":
        list_all()
    elif cmd == "verify":
        verify()
    elif cmd == "times":
        times()
    else:
        print(__doc__)
        sys.exit(1)
