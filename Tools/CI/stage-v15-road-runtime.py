#!/usr/bin/env python3
"""Build the qualified low-LOD road runtime from existing converted artifacts."""
import argparse
import hashlib
import importlib.util
import json
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent
SELECTED = {"electric-gt": 1, "formula-car": 4}
EXPANDED = {"electric-gt": 1, "muscle-car": 2, "supercar": 3, "formula-car": 4}
CAP = 8 * 1024 * 1024

def require(value, reason):
    if not value:
        raise ValueError(reason)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def read(path, extent, digest):
    require(path.is_file() and not path.is_symlink(), f"regular file {path}")
    require(0 < extent <= CAP and path.stat().st_size == extent, f"extent {path}")
    data = path.read_bytes()
    require(sha(data) == digest, f"digest {path}")
    return data

def write(root, name, data):
    file = root / name
    file.parent.mkdir(parents=True, exist_ok=True)
    require(not file.exists(), f"duplicate output {name}")
    file.write_bytes(data)
    return {"path": name, "bytes": len(data), "sha256": sha(data)}

def stage(source, evidence, output, binding_run=48309739251, rebuild=None):
    selected = SELECTED if binding_run == 48309739251 else EXPANDED
    require(binding_run == 48309739251 or binding_run > 48620103929, "binding provenance")
    if rebuild is not None:
        require(binding_run != 48309739251, "rebuilt pack requires four families")
    require(not output.exists(), "fresh output")
    lock = json.loads((ROOT / "v15-transport-lock.json").read_text())
    converted = json.loads((source / "CONVERSION_MANIFEST.json").read_text())
    texture = json.loads((source / "GPU/GPU_TEXTURE_MANIFEST.json").read_text())
    report = json.loads((evidence / "V15RoadBindingReport.json").read_text())
    catalogue = {x["sourceSHA256"]: x for x in texture["textures"]}
    require(len(catalogue) == len(texture["textures"]), "duplicate GPU catalogue entries")
    if rebuild is not None:
        require(len(converted["records"]) == 28 and len(report) == 13, "rebuilt full conversion and binding census")
        require(len({(x["id"], x["lod"]) for x in report}) == 13, "duplicate binding records")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        dest = Path(tmp) / "pack"
        dest.mkdir()
        rows = []
        copied = set()
        total = 0
        resident_total = 0
        for asset, family in selected.items():
            pinned = next(a for arch in lock["archives"] for a in arch["assets"] if a["id"] == asset)
            variant = next(v for v in pinned["variants"] if v["lod"] == 2)
            record = next(x for x in converted["records"] if x["id"] == asset and x["lod"] == 2)
            fit = next(x for x in report if x["id"] == asset and x["lod"] == 2)
            require(record["sourceSHA256"] == fit["sourceSHA256"] == variant["sha256"], "source lock")
            require(record["triangles"] == fit["triangles"], "conversion/binding triangle identity")
            require(fit["fit"]["bodyFits"] and fit["fit"]["axlesFit"] and fit["fit"]["forwardVerified"], "body/axle gate")
            require(fit["materialPlan"].startswith("existing native draw plan accepted "), "material gate")
            resident = int(fit["materialPlan"].split()[-2])
            require(0 < resident <= 4 * 1024 * 1024, "per family GPU budget")
            resident_total += resident + 12
            require(resident_total <= 8 * 1024 * 1024, "aggregate GPU budget")
            name = f"{asset}/lod2"
            require(record["index"] == name + ".json" and record["geometry"] == name + ".meshbin", "source path")
            index = source / record["index"]
            raw = read(index, index.stat().st_size, record["indexSHA256"])
            geo = read(source / record["geometry"], record["geometryBytes"], record["geometrySHA256"])
            parsed = json.loads(raw)
            require(parsed["sourceSHA256"] == variant["sha256"] and parsed["triangles"] == record["triangles"], "index identity")
            files = set(i["sha256"] for i in parsed["images"])
            entries = []
            for digest in sorted(files):
                entry = catalogue[digest]
                require(entry["path"] == digest + ".gpu", "texture path")
                data = read(source / "GPU" / entry["path"], entry["bytes"], entry["sha256"])
                if digest not in copied:
                    write(dest, "GPU/" + entry["path"], data)
                    copied.add(digest)
                    total += len(data)
                entries.append(entry)
            local = {"schema": texture["schema"], "status": texture["status"], "textures": entries}
            manifest = write(dest, asset + "/GPU_TEXTURE_MANIFEST.json",
                             (json.dumps(local, sort_keys=True, separators=(",", ":")) + "\n").encode())
            idx = write(dest, name + ".json", raw)
            geom = write(dest, name + ".meshbin", geo)
            total += len(raw) + len(geo) + manifest["bytes"]
            require(total <= CAP, "aggregate staging budget")
            rows.append({"family": family, "asset": asset, "lod": 2, "sourceSHA256": variant["sha256"],
                         "index": idx, "geometry": geom, "textureManifest": manifest})
        receipt = {"schema": 1, "sourceCommit": lock["stagingCommit"],
                   "conversionRun": 48207647807, "bindingRun": binding_run, "rows": rows}
        if rebuild is not None:
            receipt.update(rebuild, schema=2, conversionRun=binding_run)
        write(dest, "ROAD_RUNTIME.json", (json.dumps(receipt, sort_keys=True, indent=2) + "\n").encode())
        require(sum(x.stat().st_size for x in dest.rglob("*") if x.is_file()) <= CAP, "receipt-inclusive pack budget")
        dest.rename(output)
    print("V15_ROAD_RUNTIME PASS", len(rows), "qualified low LOD assets", total, "bytes")
if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("binding_run", type=int, nargs="?", default=48309739251)
    parser.add_argument("--producer-commit")
    args = parser.parse_args()
    rebuilt = None
    if args.producer_commit is not None:
        spec = importlib.util.spec_from_file_location("road_rebuild", ROOT / "v15-road-rebuild-provenance.py")
        provenance = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(provenance)
        rebuilt = provenance.build_receipt(ROOT.parents[1], args.producer_commit, args.binding_run)
    stage(args.source, args.evidence, args.output, args.binding_run, rebuilt)
