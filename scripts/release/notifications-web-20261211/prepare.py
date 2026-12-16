#!/usr/bin/env python3
"""Stage only the Web component and its four notification Relay dependencies."""
import argparse
import hashlib
import json
import shutil
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
recipe = Path(__file__).resolve().parent
root = recipe.parents[2]
args.output.mkdir(parents=True, exist_ok=False)
relay = args.output / "relay"
relay.mkdir()
for name in ["Dockerfile", "compile.exs"]:
    shutil.copy2(recipe / name, relay / name)
for relative in ["account_notifications.ex", "web/controllers/v3_notifications_controller.ex",
                 "push/wake_scheduler.ex", "web/router.ex"]:
    shutil.copy2(root / "ansible_relay/phoenix/lib/ansible_relay" / relative,
                 relay / Path(relative).name)
frontend = args.output / "frontend"
frontend.mkdir()
for name in ["src", "test"]:
    shutil.copytree(root / "ansible_distribution_frontend" / name, frontend / name)
for name in ["Dockerfile", "package.json", "server.mjs", "index.html"]:
    shutil.copy2(root / "ansible_distribution_frontend" / name, frontend / name)
fixtures = "contracts/identity-resolution/v1/conformance"
shutil.copytree(root / fixtures, args.output / fixtures)
shutil.copy2(recipe / "cloudbuild.json", args.output / "cloudbuild.json")
manifest = {str(p.relative_to(args.output)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(args.output.rglob("*")) if p.is_file()}
(args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(json.dumps({"directory": str(args.output), "files": len(manifest)}))
