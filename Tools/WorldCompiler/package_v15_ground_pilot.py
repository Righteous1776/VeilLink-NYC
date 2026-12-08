"""Package a bounded diagnostic surveyed road district, not a game release.
Reuse verified assets; preserve paired geometry and exact source elevation.
"""
import argparse
import hashlib
import json
import os
import shutil
import tempfile
from pathlib import Path

STATIC = "9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6"
LATTICE = "ecab5f8625b793b8dbb7d695bd2d11b3d30ff03a49ee9d4704e6357f572a6386"

def digest(data):
    return hashlib.sha256(data).hexdigest()

def read_json(path):
    return json.loads(path.read_bytes())

def write_json(path, value):
    raw = json.dumps(value, separators=(",", ":"), sort_keys=True).encode()
    path.write_bytes(raw)
    return digest(raw)

def checked_copy(source, target, size, expected):
    if size <= 0 or size > 16 * 1024 * 1024:
        raise ValueError("file extent")
    data = source.read_bytes()
    if len(data) != size or digest(data) != expected:
        raise ValueError(f"resource integrity: {source.name}")
    target.write_bytes(data)

def package(aligned, elevation, world, output, radius=2):
    if radius not in (2,4):
        raise ValueError('unsupported diagnostic extent')
    count_cells=(radius*2+1)**2
    index = read_json(aligned / "alignment-index.json")
    source = read_json(world / "world-static.index.json")
    source_mats = source["materialProtocol"]["materials"]
    mats = read_json(aligned / "materials.json")
    if index["schema"] != "nyc-v15-draped-ground-candidate.v1" or index["status"] != "candidate-not-active":
        raise ValueError("candidate format")
    if index["sourceStaticSHA256"] != STATIC or source["binarySHA256"] != STATIC or index["sourceLatticeSHA256"] != LATTICE or mats != source_mats:
        raise ValueError("source identity")
    if len(index["tiles"]) != 256 or len({(r["x"], r["z"]) for r in index["tiles"]}) != 256:
        raise ValueError("pilot source coverage")
    # 320 m square, with an outer one-cell residency halo around the
    # central 192 m movement zone. No continuation into the legacy world.
    rows = [r for r in index["tiles"] if -radius <= r["x"] <= radius and -radius <= r["z"] <= radius]
    if len(rows) != count_cells:
        raise ValueError("diagnostic district coverage")
    dem = read_json(elevation / "index.json")
    receipt = read_json(elevation / "source-receipt.json")
    if dem["format"] != "NYCELEV-PACK1" or dem["spacing"] != 1 or receipt["mosaicSamplesSHA256"] != LATTICE:
        raise ValueError("survey source")
    binary = (elevation / "height.bin").read_bytes()
    if len(binary) != dem["byteCount"]:
        raise ValueError("survey extent")
    if output.exists():
        raise ValueError("output exists")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        root = Path(tmp) / "V15GroundPilot"
        root.mkdir()
        ground = root / "Ground"
        ground.mkdir()
        e = root / "Elevation"
        e.mkdir()
        for row in rows:
            x, z, count = row["x"], row["z"], row["triangles"]
            if not 1 <= count <= 131072:
                raise ValueError("ground budget")
            name = f"{x}_{z}.tri"
            checked_copy(aligned / name, ground / name, count * 36, row["geometrySHA256"])
            next_triangle = 0
            for i, p in enumerate(row["pages"]):
                if p["page"] != i or p["stem"] != f"{x}_{z}_p{i}" or p["firstTriangle"] != next_triangle or not 1 <= p["triangles"] <= 16000:
                    raise ValueError("page ordering")
                next_triangle += p["triangles"]
                for ext, stride, key in (("metal",48,"geometrySHA256"),("mat",2,"materialSHA256"),("uvn",36,"attributeSHA256")):
                    n = p["stem"] + "." + ext
                    checked_copy(aligned / n, ground / n, p["triangles"] * stride, p[key])
            if next_triangle != count:
                raise ValueError("page coverage")
        # Make a self-contained subset of the verified elevation atlas.
        selected = []
        data = bytearray()
        cursor = 0
        for r in dem["tiles"]:
            if r["offset"] != cursor or r["length"] != 16924:
                raise ValueError("elevation spans")
            b = binary[cursor:cursor+r["length"]]
            cursor += r["length"]
            if digest(b) != r["sha256"]:
                raise ValueError("elevation digest")
            if -radius <= r["x"] <= radius and -radius <= r["z"] <= radius:
                selected.append(dict(r,offset=len(data)))
                data.extend(b)
        if cursor != len(binary) or len(selected) != count_cells:
            raise ValueError("elevation coverage")
        e_index = dict(dem,tiles=selected,byteCount=len(data))
        (e / "height.bin").write_bytes(data)
        e_digest = write_json(e / "index.json", e_index)
        subset = dict(index,tiles=rows,triangles=sum(r["triangles"] for r in rows))
        subset["districtOnly"] = True
        # Regional aggregate stats in the original index describe a larger
        # extent. The runtime only consumes the cell rows and count.
        i_digest = write_json(ground / "alignment-index.json", subset)
        m_digest = write_json(ground / "materials.json", mats)
        manifest = dict(
            schema="nyc-v15-ground-pilot.v1",status="diagnostic-only",
            sourceStaticSHA256=STATIC,sourceLatticeSHA256=LATTICE,
            minCell=-radius,maxCell=radius,minMovement=(-radius+1)*64,maxMovement=radius*64,
            cells=count_cells,triangles=subset["triangles"],
            groundIndexSHA256=i_digest,materialsSHA256=m_digest,
            elevationIndexSHA256=e_digest,
            elevationBinarySHA256=digest(data),
            originalAlignedTriangles=index["triangles"],
            sourceWorldArtifact=16063494903,
            sourceElevationArtifact=16132741457
        )
        write_json(root / "pilot.json", manifest)
        os.rename(root,output)
    size = sum(p.stat().st_size for p in output.rglob("*") if p.is_file())
    print(json.dumps(dict(cells=count_cells,triangles=subset["triangles"],bytes=size,status="diagnostic-only")))

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    for name in ("aligned","elevation","world","output"):
        p.add_argument(name,type=Path)
    p.add_argument('--radius',type=int,choices=(2,4),default=2)
    a=p.parse_args()
    package(a.aligned,a.elevation,a.world,a.output,a.radius)
