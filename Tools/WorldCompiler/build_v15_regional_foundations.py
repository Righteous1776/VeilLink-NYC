"""Regional original building groups and actual foundation mesh generation.

The old 110-cell world is a separate ownership domain. A group touching it
or a missing source region stays held in its entirety. Source massing
metadata is translated only in Y. Foundation/solid payloads remain
candidates until the road and static ownership composition is complete.
"""
import argparse
from collections import Counter,OrderedDict,defaultdict
import json
import math
import os
from pathlib import Path
import struct
import tempfile

import numpy as np
from shapely.geometry import box
from shapely.ops import unary_union

from build_v15_regional_terrain_mesh import decode_mesh,index_json
from v15_urban_sources import (
    MASS_SHA,STATIC_SHA,Spatial,load_masses,load_domains,lane_hazards,
    protected_landmarks,protected_static_surfaces,pack_rows,sha,f32,
)
from v15_urban_grade import classify
from v15_authority_terrain_field import TerrainField,TriangleTile,cell_candidates
from v15_urban_mesh import CellMesh
from reconcile_v15_foundation_authority import reconcile_group,emit_level,encode,decode

TERRAIN_PIN="b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
VERIFICATION_PIN="9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199"
SCHEMA="nyc-v15-regional-foundation-candidate.v1"
DOMAIN=box(-1536,-1536,1536,1536)
FROZEN=box(-320,-320,384,320)
STEP=8192
MAX_CELL_TRIANGLES=131072
MAX_CELL_OBSTACLES=8000
MAX_GROUP_CELLS=64
MAX_GROUP_AREA=40000
MAX_PAYLOAD=8*1024*1024


def require(value,label):
    if not value:
        raise ValueError(label)


def json_bytes(value):
    return json.dumps(value,separators=(",",":"),allow_nan=False,sort_keys=True).encode()


class RegionalField(TerrainField):
    """The existing affine footprint/edge solver on the exact regional mesh.

    The cache is local to this compilation. Partial tiles are supported
    only when the actual query shape is fully covered by present faces.
    """
    def __init__(self,root,limit=9):
        root=Path(root)
        raw,m=index_json(root/"regional-mesh.json",16*1024*1024)
        checked,v=index_json(root/"verification.json",65536)
        require(sha(raw)==TERRAIN_PIN and sha(checked)==VERIFICATION_PIN and
                m["schema"]=="nyc-v15-regional-terrain-mesh.v1" and
                v["status"]=="terrain-only-verified" and v["sourceMeshSHA256"]==TERRAIN_PIN and
                not m["runtimeQualifiedCells"] and not v["runtimeQualifiedCells"],"regional field lineage")
        require(1<=limit<=16,"regional field cache")
        self.rows={(r["x"],r["z"]):r for r in m["rows"]}
        require(len(self.rows)==len(m["rows"])==2259 and m["inheritedCells"]==110,"regional field rows")
        self.extent=set(self.rows);self.domain=DOMAIN;self.cache=OrderedDict();self.limit=limit
        self.root=root;self.manifest=m
        require((root/"mesh.bin").stat().st_size==m["byteCount"],"regional mesh extent")
        self.file=(root/"mesh.bin").open("rb")

    def close(self):
        self.cache.clear()
        self.file.close()

    def __enter__(self):
        return self

    def __exit__(self,*args):
        self.close()

    def tile(self,key):
        if key in self.cache:
            self.cache.move_to_end(key)
            return self.cache[key]
        require(key in self.rows,"regional field missing tile")
        r=self.rows[key]
        require(0<r["bytes"]<=MAX_PAYLOAD,"regional field tile extent")
        self.file.seek(r["offset"])
        data=self.file.read(r["bytes"])
        require(len(data)==r["bytes"] and sha(data)==r["sha256"],"regional field tile checksum")
        v,t=decode_mesh(data,key)
        require(len(v)==r["vertices"] and len(t)==r["triangles"],"regional field mesh census")
        value=TriangleTile(key,v,t,expected_area=r["sourceQuads"])
        self.cache[key]=value
        if len(self.cache)>self.limit:
            self.cache.popitem(last=False)
        return value


def group_keys(group,field):
    # Touching-cell memberships preserve the original body's complete
    # spatial coverage; no geometrical member is truncated at the edge.
    x0,z0,x1,z1=group.full_footprint.bounds
    require((math.ceil(x1)-math.floor(x0))*(math.ceil(z1)-math.floor(z0))<=MAX_GROUP_AREA,
            "group area budget")
    keys=set(cell_candidates((x0,z0,x1,z1),field.extent))
    keys={k for k in keys if group.full_footprint.intersects(box(k[0]*64,k[1]*64,(k[0]+1)*64,(k[1]+1)*64))}
    require(0<len(keys)<=MAX_GROUP_CELLS,"group membership budget")
    support=unary_union([box(x*64,z*64,(x+1)*64,(z+1)*64) for x,z in keys])
    require(support.covers(group.full_footprint),"group missing terrain cell")
    require(all(not (-5<=x<=5 and -5<=z<=4) for x,z in keys),"group touches inherited world")
    return keys


class SemanticCellMesh(CellMesh):
    """Record source emission semantics, without altering visual bytes.

    A run identifies the original group and actual successful emission
    kind. Slivers dropped by CellMesh.add never receive a face ordinal.
    The legacy NYCFND01 payload and its manifest remain unchanged.
    """
    def __init__(self, x, z, *, position_step, group_id):
        super().__init__(x, z, position_step=position_step)
        self.group_id = group_id
        self.semantic_runs = []

    def add(self, tri, rgb, kind, contact=False, preserve=False):
        require(kind in ("pad", "skirt", "building") and not contact,
                "regional foundation emission kind")
        first = self.triangles
        area = super().add(tri, rgb, kind, contact, preserve)
        count = self.triangles-first
        require(count in (0,1), "semantic emission extent")
        if count:
            if (self.semantic_runs and self.semantic_runs[-1][0:2] ==
                    (self.group_id, kind) and
                    self.semantic_runs[-1][2]+self.semantic_runs[-1][3] == first):
                group, tag, start, n = self.semantic_runs[-1]
                self.semantic_runs[-1] = (group, tag, start, n+1)
            else:
                self.semantic_runs.append((self.group_id, kind, first, 1))
        return area


def emitted_group(group,field):
    """Prepare a complete group transaction. Every cell succeeds or none."""
    keys=group_keys(group,field)
    cells={};component_ids=set();ground_ids=set()
    for key in sorted(keys):
        c=SemanticCellMesh(*key,position_step=STEP,group_id=group.id)
        emit_level(c,group,field)
        for m in group.members:
            if m.footprint().intersects(c.cell_shape):
                c.building(m,group)
        raw=encode(c)
        visual,ground,air,counts=decode(raw,key)
        require(len(visual)>0 or len(air)>0,"empty group cell")
        require(set(air)<=set(m.id for m in group.members) and set(ground)<=set(group.ground_ids),
                "group obstacle identity")
        require(counts["buildingTriangles"]+counts["padTriangles"]==len(visual),"group visual counts")
        component_ids.update(air);ground_ids.update(ground)
        cells[key]=c
    require(component_ids=={m.id for m in group.members} and ground_ids==set(group.ground_ids),
            "group atomic membership")
    return cells


def fits(target,addition):
    return target.triangles+addition.triangles<=MAX_CELL_TRIANGLES and \
        len(target.ground_boxes)+len(addition.ground_boxes)<=MAX_CELL_OBSTACLES and \
        len(target.air_boxes)+len(addition.air_boxes)<=MAX_CELL_OBSTACLES and \
        not set(target.air_boxes)&set(addition.air_boxes)


def merge(target,addition):
    require(fits(target,addition) and (target.x,target.z)==(addition.x,addition.z),"foundation cell merge")
    first=target.triangles
    require(isinstance(target,SemanticCellMesh) and isinstance(addition,SemanticCellMesh),
            "semantic cell merge")
    target.semantic_runs.extend((group,kind,first+start,count)
                                for group,kind,start,count in addition.semantic_runs)
    target.visual.extend(addition.visual)
    target.ground_boxes.update(addition.ground_boxes)
    target.air_boxes.update(addition.air_boxes)
    target.counters.update(addition.counters)


def prepare_groups(groups,records,field):
    rows={r["id"]:dict(r) for r in records}
    admitted={};cells={};membership=defaultdict(list)
    for g in sorted(groups,key=lambda q:q.id):
        try:
            # Reconcile continuous cut/fill on the exact terrain, then
            # preflight the full emitted skirt and native solid membership.
            group,detail=reconcile_group(field,g,None)
            if group is None:
                rows[g.id].update(status="review",reason="final-terrain-grade-limit")
                continue
            staged=emitted_group(group,field)
        except ValueError as exc:
            rows[g.id].update(status="review",reason="regional-geometry-review",detail=str(exc)[:160])
            continue
        if any(k in cells and not fits(cells[k],c) for k,c in staged.items()):
            rows[g.id].update(status="review",reason="regional-cell-budget")
            continue
        for k,c in staged.items():
            if k in cells:merge(cells[k],c)
            else:cells[k]=c
            membership[k].append(group.id)
        admitted[g.id]=group
        rows[g.id].update(detail,status="candidate-foundation",reason=None,
                          memberships=[list(k) for k in sorted(staged)])
    require(len(rows)==len(records),"group record census")
    return admitted,cells,membership,rows


def mass_records(world):
    index,raw=pack_rows(world,"world-massing","nyc-native-massing.v2",MASS_SHA)
    unique={};members=defaultdict(set)
    for row in index["chunks"]:
        k=row["x"],row["z"]
        for offset in range(row["offset"],row["offset"]+row["bytes"],48):
            source=raw[offset:offset+48]
            ident=struct.unpack_from("<I",source)[0]
            require(ident not in unique or unique[ident]==source,"original mass duplicate")
            require(k not in members[ident],"original mass duplicate membership")
            unique[ident]=source;members[ident].add(k)
    require(set(unique)==set(range(index["sourceCount"])),"original mass IDs")
    return unique,members


def translate_record(raw,mass,offset):
    require(len(raw)==48 and sha(raw)==mass.raw_hash and math.isfinite(offset),"translation source")
    output=bytearray(raw)
    struct.pack_into("<f",output,12,f32(mass.y+offset))
    require(output[:12]==raw[:12] and output[16:]==raw[16:],"nonvertical mutation")
    y=struct.unpack_from("<f",output,12)[0]
    require(abs(y-(mass.y+offset))<=.0002,"mass translation precision")
    return bytes(output)


def publish(world,terrain,domains,out,*,semantic_output=None):
    world,terrain,domains,out=map(Path,(world,terrain,domains,out))
    require(not out.exists(),"foundation output exists")
    if semantic_output is not None:
        semantic_output=Path(semantic_output)
        require(not semantic_output.exists() and not semantic_output.resolve().is_relative_to(out.resolve()),
                "external new semantic sidecar required")
    masses,roads,source_members=load_masses(world,DOMAIN)
    lots=load_domains(world,domains)
    lanes,lane_hash=lane_hazards(world,DOMAIN)
    landmarks,landmark_hash=protected_landmarks(world,DOMAIN)
    protected=protected_static_surfaces(world,DOMAIN)
    originals,all_members=mass_records(world)
    require(all(source_members[i]==all_members[i] for i in masses),"original component memberships")
    with RegionalField(terrain) as field:
        groups,records=classify(masses,lots,roads,lanes,landmarks,protected,field,
                                domain=DOMAIN,excluded=FROZEN)
        accepted,cells,membership,records=prepare_groups(groups,records,field)
        require({i for r in records.values() for i in r["members"]}==set(masses),"group coverage")
        out.parent.mkdir(parents=True,exist_ok=True)
        with tempfile.TemporaryDirectory(dir=out.parent) as td:
            stage=Path(td)/"RegionalFoundations";stage.mkdir()
            (stage/"Cells").mkdir()
            rows=[];component_rows=[];components=set();total=Counter()
            for ident,g in sorted(accepted.items()):
                for m in sorted(g.members,key=lambda m:m.id):
                    require(m.id not in components,"duplicate translated component")
                    components.add(m.id)
                    translated=translate_record(originals[m.id],m,g.offset)
                    component_rows.append((m.id,ident,translated))
            with (stage/"massing.bin").open("wb") as f:
                translations=[]
                for ident,gid,data in sorted(component_rows):
                    translations.append(dict(id=ident,group=gid,offset=f.tell(),bytes=48,
                        sourceSHA256=sha(originals[ident]),translatedSHA256=sha(data)))
                    f.write(data)
                mass_bytes=f.tell()
            found=set()
            for k,c in sorted(cells.items()):
                raw=encode(c)
                visual,ground,air,counts=decode(raw,k)
                require(len(raw)<=MAX_PAYLOAD,"foundation payload budget")
                name=f"{k[0]}_{k[1]}.fnd"
                (stage/"Cells"/name).write_bytes(raw)
                found.update(air)
                total.update(triangles=len(visual),groundMemberships=len(ground),airMemberships=len(air))
                rows.append(dict(x=k[0],z=k[1],file=name,bytes=len(raw),sha256=sha(raw),
                    sourceTerrainSHA256=field.rows[k]["sha256"],groupIDs=sorted(membership[k]),
                    groundIDs=sorted(ground),airIDs=sorted(air),triangles=len(visual),**counts))
            require(found==components,"translated components and actual obstacles agree")
            summary=dict(total,groups=len(accepted),components=len(components),cells=len(rows),
                sourceComponents=len(masses),sourceGroups=len(records),heldGroups=len(records)-len(accepted))
            result=dict(schema=SCHEMA,status="candidate-not-active",sourceTerrainSHA256=TERRAIN_PIN,
                sourceTerrainVerificationSHA256=VERIFICATION_PIN,sourceStaticSHA256=STATIC_SHA,
                sourceMassingSHA256=MASS_SHA,sourceDomainsSHA256=sha(domains.read_bytes()),
                sourceActorsSHA256=lane_hash,sourceLandmarkSHA256=landmark_hash,coordinateStep=STEP,
                gameCutFillLimitMeters=1.5,sourceBounds=[-1536,-1536,1536,1536],
                inheritedBounds=[-320,-320,384,320],summary=summary,
                reasons=dict(Counter(r["status"] for r in records.values())),
                groups=[records[i] for i in sorted(records)],cells=rows,
                translatedMassingBytes=mass_bytes,translatedMassingSHA256=sha((stage/"massing.bin").read_bytes()),
                translations=translations,runtimeQualifiedCells=[],
                limitations=["original authored lot domains, not real property",
                "diagnostic massing mesh and original translated instance payload",
                "road/ownership composition and runtime admission pending"])
            data=json_bytes(result)
            (stage/"regional-foundations.json").write_bytes(data)
            (stage/"regional-foundations.sha256").write_text(sha(data)+"\n")
            if semantic_output is not None:
                from v15_regional_foundation_semantics import capture
                capture(stage,result,cells,semantic_output)
            os.rename(stage,out)
    print("REGIONAL_FOUNDATIONS_SHA256 "+sha(data),flush=True)
    print(json.dumps(dict(summary=summary,reasons=result["reasons"])),flush=True)


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("world","terrain","domains","out"):
        p.add_argument(name,type=Path)
    p.add_argument("--semantic-output",type=Path)
    a=p.parse_args();publish(a.world,a.terrain,a.domains,a.out,semantic_output=a.semantic_output)
