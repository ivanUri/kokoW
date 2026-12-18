"""Report the locked initial P0 ledger without conflating code and evidence."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

path = Path(__file__).resolve().parents[1] / "docs" / "PROGRESS.md"
allowed = {"MISSING", "IMPLEMENTED", "CONFIGURED", "BLOCKED", "FAILED", "VERIFIED"}
rows = {}
for line in path.read_text(encoding="utf-8").splitlines():
    if not re.match(r"^\| (?:BASE|P[0-9])-\d+ \|", line):
        continue
    fields = [field.strip() for field in line.strip("|").split("|")]
    if len(fields) != 4:
        raise SystemExit(f"Invalid ledger row: {line}")
    item_id, title, status, evidence = fields
    if item_id in rows or status not in allowed or not evidence:
        raise SystemExit(f"Invalid or duplicate requirement: {item_id}")
    rows[item_id] = {"title": title, "status": status, "evidence": evidence}
if not rows:
    raise SystemExit("Empty progress ledger")

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--json", action="store_true")
args = parser.parse_args()
counts = Counter(row["status"] for row in rows.values())
report = {
    "scope": "initial P0 ledger only",
    "total": len(rows),
    "verified": counts["VERIFIED"],
    "counts": dict(sorted(counts.items())),
    "requirements": rows,
}
if args.json:
    print(json.dumps(report, indent=2))
else:
    print(f"Verified: {report['verified']}/{report['total']} ({report['scope']})")
    for status, count in report["counts"].items():
        print(f"{status}: {count}")
    for item_id, row in rows.items():
        if row["status"] != "VERIFIED":
            print(f"{item_id}: {row['status']} — {row['title']}")
