#!/usr/bin/env python3
"""Lossless installed-bundle inventory. Never alter the app or its assets."""
import hashlib
import json
from collections import defaultdict
from pathlib import Path
import sys

def inventory(root):
    root = Path(root).resolve(strict=True)
    if not root.is_dir():
        raise ValueError("expected an app directory")
    files, categories, hashes = [], defaultdict(int), defaultdict(list)
    for p in sorted(root.rglob("*")):
        if p.is_symlink() or not p.is_file():
            continue
        relative = p.relative_to(root).as_posix()
        n = p.stat().st_size
        h = hashlib.sha256()
        with p.open("rb") as f:
            for chunk in iter(lambda: f.read(1024 * 1024), b""):
                h.update(chunk)
        digest = h.hexdigest()
        category = relative.split("/", 1)[0] if "/" in relative else "(app root)"
        categories[category] += n
        row = {"path": relative, "bytes": n, "sha256": digest}
        files.append(row)
        if n:
            hashes[(digest, n)].append(relative)
    duplicates = [{"sha256": h, "bytesEach": n, "paths": paths,
                   "potentialDuplicateBytes": n * (len(paths) - 1)}
                  for (h, n), paths in hashes.items() if len(paths) > 1]
    duplicates.sort(key=lambda x: (-x["potentialDuplicateBytes"], x["sha256"]))
    return {"schema": 1, "logicalFileBytes": sum(x["bytes"] for x in files),
            "fileCount": len(files), "categories": dict(sorted(categories.items())),
            "largestFiles": sorted(files, key=lambda x: (-x["bytes"], x["path"]))[:50],
            "files": files, "identicalFileGroups": duplicates,
            "potentialDuplicateBytes": sum(x["potentialDuplicateBytes"] for x in duplicates),
            "note": "Logical regular-file bytes, not measured iOS allocated storage. Identical files may be required by distinct consumers; no automatic deletion."}

if __name__ == "__main__":
    result = inventory(sys.argv[1])
    Path(sys.argv[2]).write_text(json.dumps(result, indent=2) + "\n")
    print("App logical bytes:", result["logicalFileBytes"],
          "potential duplicates:", result["potentialDuplicateBytes"])
