#!/usr/bin/env python3
"""Install the original Hanlin portable SDK assets at this app's exact SDK pin.

Run from any directory with --sdk-checkout /path/to/original/Hanlin.
Use --check to verify installed files without changing them. This reads immutable
Git objects, so unrelated work in the original SDK checkout is never copied.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--sdk-checkout", required=True, type=Path)
parser.add_argument("--check", action="store_true")
args = parser.parse_args()
cloud = Path(__file__).resolve().parent
lock = json.loads((cloud.parent / "HanlinSDK.lock.json").read_text())
revision = lock["revision"]
if len(revision) != 40 or any(c not in "0123456789abcdef" for c in revision):
    raise SystemExit("HanlinSDK.lock.json must contain a full lowercase commit SHA")
sdk = args.sdk_checkout.resolve()
git = ["git", "-c", "safe.directory=" + str(sdk), "-C", str(sdk)]
resolved = subprocess.check_output(git + ["rev-parse", revision + "^{commit}"], text=True).strip()
if resolved != revision:
    raise SystemExit("The pinned original Hanlin SDK commit is unavailable")
destination = (cloud / "gateway" if (cloud / "gateway").is_dir() else cloud) / "hanlin-sdk"
assets = {
    "rich_document.mjs": "Scripts/SDK/rich_document.mjs",
    "Fixtures/RichDocument/catalog-template.json": "Scripts/SDK/Fixtures/RichDocument/catalog-template.json",
}
files = {}
manifest = {"source": "Original Hanlin SDK", "revision": revision, "files": {}}
for local, source in assets.items():
    body = subprocess.check_output(git + ["show", revision + ":" + source])
    files[local] = body
    manifest["files"][local] = {"source": source, "sha256": hashlib.sha256(body).hexdigest()}
files["SOURCE.json"] = (json.dumps(manifest, sort_keys=True, indent=2) + "\n").encode()
for local, body in files.items():
    target = destination / local
    if args.check:
        if not target.is_file() or target.read_bytes() != body:
            raise SystemExit("Original Hanlin SDK asset is missing or differs: " + str(target))
    else:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(body)
print(("Verified" if args.check else "Installed") + " original Hanlin SDK assets at " + revision)
