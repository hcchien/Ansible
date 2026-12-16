#!/usr/bin/env python3
"""Assemble a small, auditable release patch without unrelated worktree files."""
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
app = root / "ansible_relay/phoenix"
args.output.mkdir(parents=True, exist_ok=False)
sources = [
    (recipe / name, name) for name in ["Dockerfile", "cloudbuild.yaml", "compile.exs"]
]
for relative in [
    "db/legacy_account_mapping.ex", "legacy_follow_targets.ex", "public_reads.ex",
    "legacy_content_migration.ex", "hosted_content_store.ex", "read_model/projector.ex",
    "legacy_account_data_migration.ex", "release.ex",
]:
    sources.append((app / "lib/ansible_relay" / relative, Path(relative).name))
name = "20261211000000_create_legacy_account_mappings.exs"
sources.append((app / "priv/repo/migrations" / name, "migrations/" + name))
manifest = {}
for source, relative in sources:
    target = args.output / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    manifest[relative] = hashlib.sha256(target.read_bytes()).hexdigest()
(args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(json.dumps({"directory": str(args.output), "files": len(manifest)}, indent=2))
