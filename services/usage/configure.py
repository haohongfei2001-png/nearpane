"""Prepare the dedicated CF binding after account and database ownership are verified.

This command does not provision, publish, enable the client or read credentials.
"""
from pathlib import Path
import argparse
import json
import os
import uuid

here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("database_id", type=uuid.UUID)
parser.add_argument("account_id")
parser.add_argument("--builds", type=int, nargs="+", required=True)
args = parser.parse_args()
if args.database_id.int == 0 or len(args.account_id) != 32 or any(
        s not in "0123456789abcdef" for s in args.account_id):
    parser.error("Expected the dedicated D1 UUID and the account ID")
if min(args.builds) < 140:
    parser.error("No telemetry in older builds")
config = json.loads((here / "wrangler.local.json").read_text())
config.update(account_id=args.account_id, name="nearpane-usage", workers_dev=True)
config["d1_databases"] = [dict(binding="DB", database_id=str(args.database_id), database_name=config["name"])]
config["vars"]["RELEASES"] = ",".join(map(str, sorted(set(args.builds))))
os.umask(0o077)
with (here / "wrangler.production.json").open("x") as out:
    json.dump(config, out, indent=2)
    out.write("\n")
