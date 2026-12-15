"""Pinned terrain input adapter for the shared NYCRPG01 transport.

The producer's NAVD88 Float32 vertices and UInt32 triangle indices are
immutable. Only the disk representation changes. The original mesh
manifest, original cell SHA256 and producer verification remain authority.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

from v15_regional_page_storage import (
    TERRAIN_HEADER, MAX_TERRAIN_PAGE, MAX_LOGICAL, MAX_MANIFEST,
    bounded, integer, need, parse_json, regular, sha, valid_digest,
)

MANIFEST_PIN = "b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
VERIFICATION_PIN = "9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199"
PARENT_PIN = "0774e3621fe6394a3843462fffd9e11aa784e764bb6c3b2989724a0cae83760b"
DOMAIN = {(x, z) for x in range(-24, 24) for z in range(-24, 24)}
INHERITED = {(x, z) for x in range(-5, 6) for z in range(-5, 5)}
MAX_REQUEST = 24 * 1024 * 1024
HELD_REASONS = {
    "no-complete-source-quad", "inherited-edge-missing-source",
    "inherited-edge-displacement", "inherited-node-not-in-mesh",
}


@dataclass(frozen=True)
class TerrainPage:
    x: int
    z: int
    vertices: int
    triangles: int
    offset: int
    size: int
    digest: str

    @property
    def key(self):
        return self.x, self.z

    @property
    def resident_bytes(self):
        return self.vertices*16 + self.triangles*12

    @property
    def transport_request(self):
        return (self.size + 2*self.resident_bytes + 65536 +
                3*self.size + 65536)

    def validate(self, data):
        need(len(data) == self.size and sha(data) == self.digest,
             "terrain page SHA256 and extent")
        need(TERRAIN_HEADER.unpack_from(data) ==
             (b"NYCADP01", self.x, self.z, self.vertices, self.triangles),
             "terrain cell identity")


@dataclass(frozen=True)
class TerrainSource:
    root: Path
    manifest: bytes
    verification: bytes
    pages: tuple[TerrainPage, ...]
    size: int
    sector: str = "terrain"

    @property
    def digest(self):
        return sha(self.manifest)

    @property
    def payload_name(self):
        return "mesh.bin"

    @property
    def checksum_name(self):
        return "regional-mesh.sha256"

    @property
    def metadata(self):
        return (("regional-mesh.json", self.manifest),
                ("verification.json", self.verification))


def coordinate(x, z):
    return integer(x, -24, 23, "terrain x"), integer(z, -24, 23, "terrain z")


def displacement(value):
    need(type(value) in (float, int) and 0 <= value <= .120001,
         "inherited source displacement")
    return value


def open_terrain(root, pin=None, *, raw_payload=True):
    """Check external source pins and complete disjoint cell census.

    Fixture pins are allowed only through this test-visible function.
    The CLI always selects the retained original pins and census.
    """
    root = Path(root)
    need(root.is_dir() and not root.is_symlink(), "terrain source root")
    revision, proof_pin = (MANIFEST_PIN, VERIFICATION_PIN) if pin is None else pin
    raw = bounded(root/"regional-mesh.json", MAX_MANIFEST, revision)
    proof = bounded(root/"verification.json", 65536, proof_pin)
    m, v = parse_json(raw), parse_json(proof)
    need(m["schema"] == "nyc-v15-regional-terrain-mesh.v1" and
         m["status"] == "terrain-candidate-not-active" and
         m["verticalDatum"] == "NAVD88" and m["cellMeters"] == 64 and
         m["sourceSpacingMeters"] == 1 and m["sourceParentSHA256"] == PARENT_PIN and
         valid_digest(m["sourceIndexSHA256"]) and m["requestedCells"] == 2304 and
         m["inheritedCells"] == 110 and m["runtimeQualifiedCells"] == [] and
         m["roadQualifiedCells"] == [], "terrain manifest identity")
    need(v["schema"] == "nyc-v15-regional-terrain-verification.v1" and
         v["status"] == "terrain-only-verified" and
         v["sourceMeshSHA256"] == revision and v["summary"] == m["summary"] and
         v["geometryCells"] == m["geometryCells"] and
         v["heldCells"] == len(m["held"]) and v["absentCells"] == len(m["absent"]) and
         v["runtimeQualifiedCells"] == [], "terrain verifier identity")
    displacement(v["maximumSourceDisplacement"])
    integer(v["verifiedSeams"], 0, 4416, "verified seam count")
    need(type(m["rows"]) is list and 110 <= len(m["rows"]) <= 2304 and
         len(m["rows"]) == m["geometryCells"], "terrain geometry census")
    need(type(m["held"]) is list and type(m["absent"]) is list, "held census")
    seen, pages = set(), []
    logical = triangles = vertices = inherited = 0
    for row in m["rows"]:
        key = coordinate(row["x"], row["z"])
        need(key not in seen, "duplicate terrain cell")
        seen.add(key)
        k = integer(row["vertices"], 1, 393216, "terrain vertices")
        n = integer(row["triangles"], 1, 131072, "terrain triangles")
        quads = integer(row["sourceQuads"], 1, 4096, "source quads")
        size = 24 + 12*(k+n)
        need(size <= MAX_TERRAIN_PAGE and row["offset"] == logical and
             row["bytes"] == size and valid_digest(row["sha256"]) and
             valid_digest(row["sourceTileSHA256"]), "terrain logical span")
        displacement(row["maximumInheritedDisplacement"])
        if key in INHERITED:
            need(row["status"] == "inherited" and quads == 4096, "predecessor cell")
            inherited += 1
        else:
            need(row["status"] == "survey-plane", "regional source cell")
        page = TerrainPage(*key, k, n, logical, size, row["sha256"])
        need(page.transport_request <= MAX_REQUEST, "native decode reservation")
        pages.append(page)
        logical += size
        vertices += k
        triangles += n
    for row in m["held"]:
        key = coordinate(row["x"], row["z"])
        need(key not in seen and row["reason"] in HELD_REASONS, "held terrain cell")
        seen.add(key)
    for row in m["absent"]:
        need(type(row) is list and len(row) == 2, "absent coordinate")
        key = coordinate(*row)
        need(key not in seen, "absent overlaps geometry")
        seen.add(key)
    need(seen == DOMAIN and inherited == 110 and
         m["indexedSurveyCells"] == len(pages)+len(m["held"]) and
         logical == m["byteCount"] <= MAX_LOGICAL, "complete terrain domain")
    summary = m["summary"]
    need(summary["triangles"] == triangles and summary["vertices"] == vertices and
         summary["inherited"] == 110 and summary.get("generated", 0) == len(pages)-110,
         "terrain summary")
    if pin is None:
        need(len(pages) == 2259 and len(m["held"]) == 1 and len(m["absent"]) == 44 and
             triangles == 19664746, "retained real terrain totals")
    if raw_payload:
        regular(root/"mesh.bin", MAX_LOGICAL, exact=logical)
    else:
        need(regular(root/"mesh.bin", MAX_LOGICAL)<=logical, "compact terrain extent")
    return TerrainSource(root, raw, proof, tuple(pages), logical)
