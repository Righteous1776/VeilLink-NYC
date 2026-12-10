"""Conservative legacy preview-strip replacement candidates, not activation.

A legacy strip is a material-6 massing box, not an authoritative road surface.
Only complete, strictly interior footprint coverage by authenticated original
at-grade road-surface fragments can qualify for subsequent visual review.
Sidewalks, parks, curbs, raised geometry and approximate matches cannot qualify.
"""
import argparse
from collections import Counter, defaultdict
import json
import hashlib
import math
import os
from pathlib import Path
import tempfile

import numpy as np
import shapely
from shapely.strtree import STRtree
from shapely.geometry import Polygon, box
from shapely.ops import unary_union

from build_v15_primary_ownership import (
    COMPLETE_SHA, EXTENT, DOMAIN, classify_static, expand_runs, verify_projected_source,
)
from v15_urban_sources import Mass, MASS_SHA, STATIC_SHA, pack_rows, read_bytes, sha

OWNERSHIP_SHA = "d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
from v15_indexed_road_pages import decode
from v15_complete_road_clipping import Page

SCHEMA = "nyc-v15-legacy-road-coverage.v2"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def ordered_rows(rows):
    result = {(r["x"], r["z"]): r for r in rows}
    require(len(rows) == len(result) == 81 and set(result) == EXTENT,
            "coverage cell identity")
    return result


def verify_cell_ancestry(source, receipt, prior, final):
    require(source["sha256"] == receipt["legacyStaticSHA256"] and
            source["offset"] == receipt["legacyStaticOffset"] and
            source["count"] == receipt["legacyStaticTriangles"],
            "coverage original static ancestry")
    # The complete composer clips original projected roads around foundations.
    # The prior and final road hashes are different identities by design.
    require(final["status"] == "admitted" and
            prior["geometrySHA256"] == final["sourceRoadGeometrySHA256"] and
            final["roadGeometrySHA256"] == receipt["sourceRoadSHA256"] and
            final["contactSHA256"] == receipt["sourceContactSHA256"] and
            final["terrainSHA256"] == receipt["terrainSHA256"],
            "coverage prior/final geometry ancestry")


class FinalRoadCoverage:
    """Authenticate indexed render pages and matching native contact.

    Only road-surface faces contribute to the replacement proof. Foundation
    masks may have removed part of the original road; source area alone is
    insufficient. Keep processing cell-local and only decode cells needed by
    an interior source-qualified strip.
    """
    def __init__(self, root, ownership):
        self.root = root
        raw = (root / "complete.json").read_bytes()
        require(sha(raw) == COMPLETE_SHA == ownership["sourceCompleteSHA256"],
                "final complete receipt pin")
        manifest = json.loads(raw)
        require(manifest["schema"] == "nyc-v15-complete-urban.v1" and
                manifest["status"] == "diagnostic-only" and
                manifest["sourceRoadSHA256"] == ownership["sourceRoadSHA256"],
                "final complete identity")
        folder = root / "Roads"
        parent_raw = (folder / "curve-roads.json").read_bytes()
        index_raw = (folder / "indexed.json").read_bytes()
        materials_raw = (folder / "materials.json").read_bytes()
        require(sha(parent_raw) == manifest["roadParentSHA256"] and
                sha(index_raw) == manifest["roadIndexSHA256"] and
                sha(materials_raw) == manifest["materialTableSHA256"],
                "final submanifest hashes")
        parent, index, self.table = map(json.loads, (parent_raw, index_raw, materials_raw))
        require(parent["sourceRoadSHA256"] == ownership["sourceRoadSHA256"] and
                index["sourceRoadSHA256"] == sha(parent_raw) and
                index["materialTableSHA256"] == sha(materials_raw),
                "final submanifest ancestry")
        self.rows = ordered_rows(manifest["cells"])
        self.parents = ordered_rows(parent["cells"])
        self.indexes = ordered_rows(index["cells"])
        self.family = np.asarray([m["family"] for m in self.table])
        self.decoded = set()

    def geometry(self, key):
        x, z = key
        row, parent, index = self.rows[key], self.parents[key], self.indexes[key]
        require(row["status"] == "admitted" and
                parent["status"] == "classified-candidate" and
                index["status"] == "indexed-candidate" and
                row["sourceRoadGeometrySHA256"] == parent["sourcePriorGeometrySHA256"] and
                row["roadGeometrySHA256"] == parent["geometrySHA256"] == index["sourceGeometrySHA256"] and
                row["terrainSHA256"] == parent["sourceMeshSHA256"] and
                len(index["pages"]) == len(parent["pages"]) == row["roadPages"],
                "final indexed cell identity")
        cursor = 0
        geometry_hash = hashlib.sha256()
        contact_hash = hashlib.sha256()
        contact_count = 0
        selected = []
        for j, (q, p) in enumerate(zip(index["pages"], parent["pages"])):
            name = f"{x}_{z}_p{j}.idx"
            require(q["file"] == name and q["page"] == p["page"] == j and
                    q["firstTriangle"] == p["firstTriangle"] == cursor and
                    0 < q["triangles"] == p["triangles"] <= 16000,
                    "final indexed page ordering")
            raw = read_bytes(self.root / "Roads" / name, q["bytes"], q["sha256"], 2*1024*1024)
            g, a, m, n = decode(raw, x, z, j)
            require(n == q["vertices"] and
                    sha(g) == q["sourceGeometrySHA256"] == p["geometrySHA256"] and
                    sha(a) == q["sourceAttributeSHA256"] == p["attributeSHA256"] and
                    sha(m) == q["sourceMaterialSHA256"] == p["materialSHA256"],
                    "final indexed page expansion")
            page = Page.read(g, a, m)
            page.validate(self.table)
            require(len(page) == q["triangles"], "final indexed triangle count")
            xyz = page.world_xyz(x,z)
            families = self.family[page.materials]
            contact = xyz[families != "curb"]
            geometry_hash.update(xyz.tobytes())
            contact_hash.update(contact.tobytes())
            contact_count += len(contact)
            cursor += len(page)
            selected.append(xyz[families == "road-surface"][:, :, [0,2]].astype(np.float64))
        require(cursor == row["roadTriangles"] and contact_count == row["contactTriangles"] and
                geometry_hash.hexdigest() == row["roadGeometrySHA256"] and
                contact_hash.hexdigest() == row["contactSHA256"],
                "final geometry/contact digest")
        require(row["contactFile"] == f"{x}_{z}.tri" and row["contactBytes"] == contact_count*36,
                "final contact file identity")
        read_bytes(self.root / "Contact" / row["contactFile"], row["contactBytes"],
                   row["contactSHA256"], 131072*36)
        coords = np.concatenate(selected)
        polys = shapely.polygons(coords)
        require(bool(shapely.is_valid(polys).all()) and bool((shapely.area(polys)>0).all()),
                "final road polygons")
        self.decoded.add(key)
        return polys

    def qualify(self, candidates, masses):
        """Build one spatial index at a time, reusing it for all relevant strips."""
        by_cell = defaultdict(list)
        for row in candidates:
            for x,z in row["members"]:
                by_cell[x,z].append(row["id"])
        pieces = defaultdict(dict)
        for key, ids in sorted(by_cell.items()):
            polys = self.geometry(key)
            tree = STRtree(polys)
            for ident in ids:
                footprint = masses[ident].footprint()
                selected = tree.query(footprint, predicate="intersects")
                pieces[ident][key] = unary_union(polys[selected])
        for row in candidates:
            ident = row["id"]
            final = classify_strip(masses[ident].footprint(),
                                   {tuple(k) for k in row["members"]},
                                   pieces[ident])
            require(final is not None and final["status"] != "boundary-review",
                    "final qualified strip extent")
            row["finalCoverage"] = final
            row["status"] = ("final-horizontal-candidate"
                             if final["status"] == "horizontal-replacement-candidate"
                             else "final-coverage-gap")


def authenticated_coverage(world, roads, ownership, final):
    """Reconstruct horizontal road coverage from exact admitted source IDs.

    The already verified projection ledger preserves each source ordinal.
    The result measures original horizontal coverage, not a new claim about
    vertical clearance, bridge semantics or rendered pixel parity.
    """
    index, geometry = pack_rows(world, "world-static", "nyc-native-static.v1", STATIC_SHA)
    proto = index["materialProtocol"]
    materials = read_bytes(world / "world-static.materials.bin", proto["bytes"], proto["sha256"])
    require(sha(materials) == ownership["sourceLegacyMaterialSHA256"], "material parent")
    table = proto["materials"]
    road_raw = (roads / "curve-roads.json").read_bytes()
    require(sha(road_raw) == ownership["sourceRoadSHA256"], "road parent")
    road_manifest = json.loads(road_raw)
    require(road_manifest["sourceBoundedAuthority"] is True and
            road_manifest["sourceStaticSHA256"] == STATIC_SHA and
            road_manifest["sourceMaterialSHA256"] == sha(materials),
            "road authority")
    rows = ordered_rows(road_manifest["cells"])
    receipts = ordered_rows(ownership["cells"])
    source = {(r["x"], r["z"]): r for r in index["chunks"] if (r["x"], r["z"]) in EXTENT}
    require(set(source) == EXTENT, "legacy static extent")
    coverage, details = {}, {}
    for key in sorted(EXTENT):
        x, z = key
        row, receipt, road = source[key], receipts[key], rows[key]
        verify_cell_ancestry(row, receipt, road, final.rows[key])
        selected, _, _ = classify_static(row, geometry, materials, table)
        require(selected == expand_runs(receipt["replaceStaticRuns"], row["count"]),
                "coverage source partition")
        verify_projected_source(roads, road, row, selected)
        vertices = np.frombuffer(geometry, dtype="<f4", offset=row["offset"],
                                 count=row["count"] * 12).reshape(-1, 3, 4)
        first = row["offset"] // 48
        ids = np.frombuffer(materials, dtype="<u2", offset=first * 2, count=row["count"])
        bounds = box(x * 64, z * 64, (x + 1) * 64, (z + 1) * 64)
        polygons, ordinals = [], []
        for ordinal in selected:
            if table[int(ids[ordinal])]["family"] != "road-surface":
                continue
            shape = Polygon([(float(v[0]) + x * 64, float(v[2]) + z * 64)
                             for v in vertices[ordinal]])
            require(shape.is_valid and shape.area > 0, "source road polygon")
            # Source geometry is chunk-clipped; never grant coverage outside
            # the exact admitted cell, even when a Float32 edge rounds out.
            clipped = shape.intersection(bounds)
            if clipped.area > 0:
                polygons.append(clipped)
                ordinals.append(first + ordinal)
        merged = unary_union(polygons)
        require(merged.is_valid and math.isfinite(merged.area), "road union")
        coverage[key] = merged
        details[key] = dict(x=x, z=z, sourceOrdinals=ordinals,
                            sourceArea=merged.area,
                            sourceRoadSHA256=receipt["sourceRoadSHA256"],
                            sourcePriorRoadSHA256=road["geometrySHA256"])
    return coverage, details


def read_strips(world):
    """Check all duplicated records; retain original IDs and memberships."""
    index, raw = pack_rows(world, "world-massing", "nyc-native-massing.v2", MASS_SHA)
    seen, memberships = {}, defaultdict(set)
    all_ids = {}
    for row in index["chunks"]:
        key = row["x"], row["z"]
        for offset in range(row["offset"], row["offset"] + row["bytes"], 48):
            record = raw[offset:offset + 48]
            mass = Mass.decode(record)
            require(mass.id not in all_ids or all_ids[mass.id] == mass.raw_hash,
                    "massing source alias")
            all_ids[mass.id] = mass.raw_hash
            if mass.material != 6:
                continue
            require(mass.id not in seen or seen[mass.id] == mass, "strip source alias")
            require(key not in memberships[mass.id], "duplicate strip membership")
            seen[mass.id] = mass
            memberships[mass.id].add(key)
    require(set(all_ids) == set(range(index["sourceCount"])) and
            len(seen) == index["counts"]["road"], "strip source completeness")
    # Validate all original AABB memberships, not just the 81-cell crop.
    for ident, mass in seen.items():
        c, s = abs(math.cos(mass.yaw)), abs(math.sin(mass.yaw))
        ex = (c * mass.width + s * mass.depth) / 2
        ez = (s * mass.width + c * mass.depth) / 2
        expected = {(x, z)
                    for x in range(math.floor((mass.x-ex)/64), math.floor((mass.x+ex)/64)+1)
                    for z in range(math.floor((mass.z-ez)/64), math.floor((mass.z+ez)/64)+1)}
        require(expected == memberships[ident], "strip source membership")
    return seen, memberships


def classify_strip(footprint, members, coverage, domain=DOMAIN):
    """Strict whole-object test: never suppress one copy of a shared strip."""
    require(footprint.is_valid and footprint.area > 0, "strip footprint")
    require(bool(members), "strip membership absent")
    in_domain = footprint.intersection(domain)
    if in_domain.area <= 0:
        return None
    # Union the cell-owned coverage before intersecting the rotated object.
    # Splitting the object itself at every seam introduces tiny floating
    # point slivers even when the complete coverage contains it exactly.
    pieces = []
    for key in sorted(members):
        if key not in coverage:
            continue
        x, z = key
        cell = box(x*64, z*64, (x+1)*64, (z+1)*64)
        if not footprint.intersects(cell):
            continue
        pieces.append(coverage[key].intersection(cell))
    merged = unary_union(pieces)
    covered = footprint.intersection(merged)
    uncovered = footprint.difference(merged)
    outside = footprint.difference(domain)
    require(covered.is_valid and uncovered.is_valid and
            math.isfinite(uncovered.area), "strip coverage geometry")
    if not members.issubset(coverage) or not domain.contains_properly(footprint):
        status = "boundary-review"
    elif not merged.covers(footprint):
        # A near-zero uncovered area is still not a proof of containment.
        status = "coverage-gap"
    else:
        status = "horizontal-replacement-candidate"
    return dict(status=status, footprintArea=footprint.area,
                coveredArea=covered.area, uncoveredArea=uncovered.area,
                outsideArea=outside.area, members=[list(k) for k in sorted(members)])


def build(world, roads, ownership_path, complete, out):
    raw = ownership_path.read_bytes()
    require(0 < len(raw) <= 8*1024*1024 and sha(raw) == OWNERSHIP_SHA,
            "primary ownership receipt pin")
    ownership = json.loads(raw)
    require(ownership["schema"] == "nyc-v15-primary-ownership.v1" and
            ownership["status"] == "candidate-not-active" and
            ownership["sourceLegacyStaticSHA256"] == STATIC_SHA and
            ownership["sourceLegacyMassingSHA256"] == MASS_SHA,
            "primary ownership identity")
    final = FinalRoadCoverage(complete, ownership)
    coverage, details = authenticated_coverage(world, roads, ownership, final)
    strips, memberships = read_strips(world)
    rows, totals = [], Counter()
    for ident, mass in sorted(strips.items()):
        candidate = classify_strip(mass.footprint(), memberships[ident], coverage)
        if candidate is None:
            totals["outside"] += 1
            continue
        totals[candidate["status"]] += 1
        rows.append(dict(id=ident, sourceSHA256=mass.raw_hash,
                         sourceMaterial=mass.material, center=[mass.x,mass.y,mass.z],
                         dimensions=[mass.width,mass.height,mass.depth],
                         yaw=mass.yaw, **candidate))
    candidates = [r for r in rows if r["status"] == "horizontal-replacement-candidate"]
    final.qualify(candidates, strips)
    totals = Counter({"outside": totals["outside"]})
    totals.update(r["status"] for r in rows)
    require(sum(totals.values()) == len(strips), "strip accounting")
    result = dict(schema=SCHEMA, status="candidate-not-active",
                  sourceOwnershipSHA256=OWNERSHIP_SHA,
                  sourceRoadSHA256=ownership["sourceRoadSHA256"],
                  sourceMassingSHA256=MASS_SHA, sourceStaticSHA256=STATIC_SHA,
                  sourceCompleteSHA256=COMPLETE_SHA, finalVerifiedCells=len(final.decoded),
                  sourceQualifiedStrips=len(candidates),
                  sourceStripCount=len(strips), intersectingStrips=len(rows),
                  counts=dict(totals), cells=list(details.values()), strips=rows,
                  canActivateDefaultWorld=False,
                  limitations=["Horizontal source and final indexed-render footprint evidence only",
                               "Vertical structure, semantic ownership, original renderer and boundary acceptance remain required",
                               "No runtime suppression or IPA"])
    out.parent.mkdir(parents=True, exist_ok=True)
    require(not out.exists(), "output exists")
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        stage = Path(temp) / "coverage"
        stage.mkdir()
        payload = json.dumps(result, separators=(",",":"), allow_nan=False).encode()
        (stage / "coverage.json").write_bytes(payload)
        (stage / "coverage.sha256").write_text(sha(payload) + "\n")
        os.rename(stage, out)
    print(json.dumps(dict(sourceStripCount=len(strips), intersectingStrips=len(rows),
                          counts=dict(totals), sha256=sha(payload))))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for name in ("world", "roads", "ownership", "complete", "out"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    build(args.world, args.roads, args.ownership, args.complete, args.out)
