"""Compose all expanded city cells and publish a non-authorizing handoff.

The packet is shared by Batch 01/02/03, but is not a runtime admission
receipt. No authored parcel, parked model or interaction may be activated
from this candidate, including cells with zero unresolved massing.
"""
import argparse
from collections import Counter,defaultdict
import json
from pathlib import Path
import os
import tempfile

from shapely.geometry import box
from build_v15_primary_terrain_extension import read,WORKLIST_SHA
from build_v15_primary_foundation_delta import EXTENSION_SHA
from build_v15_primary_inner_patch import DELTA_SHA,rows,file
from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,require,classify_static,verify_projected_source
from compile_v15_complete_urban import get_mask,prepare_cell
from reconcile_v15_foundation_authority import decode,encode
from v15_urban_mesh import CellMesh
from v15_urban_sources import load_masses,pack_rows,read_bytes,sha,STATIC_SHA,MASS_SHA
from v15_indexed_road_pages import decode as decode_road
import numpy as np

PATCH_SHA="f3dfe5e04afbbe43437b4e67e676581adc532b0fbc11dc47dd75f4f9ad0ba1f2"
OUTER_SHA="23cbc88c187a75e31249205e402c9d8cda37dcd72189a9bf608f9763da789f79"
OWNERSHIP_SHA="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
SCHEMA="nyc-v15-expanded-world-candidate.v1"

def sources_in_domain(masses,membership,domain,keys,owners):
    resolved=defaultdict(set);unresolved=defaultdict(set)
    for i,m in masses.items():
        if not m.footprint().intersects(domain):continue
        for k in membership[i]&keys:
            (resolved if i in owners else unresolved)[k].add(i)
    return resolved,unresolved

def copy_verified(root,stage,name,n,digest):
    raw=read_bytes(root/name,n,digest,16*1024*1024)
    (stage/name).write_bytes(raw)
    return raw

def copy_composed(root,stage,receipt,index,parent):
    key=receipt["x"],receipt["z"]
    require(index["status"]=="indexed-candidate" and index["sourceGeometrySHA256"]==receipt["roadGeometrySHA256"] and
            parent["geometrySHA256"]==receipt["roadGeometrySHA256"],"composed source identity")
    require(len(index["pages"])==len(parent["pages"])==receipt["roadPages"],"composed page count")
    total=0
    for i,(p,q) in enumerate(zip(index["pages"],parent["pages"])):
        require(p["page"]==q["page"]==i and p["firstTriangle"]==q["firstTriangle"]==total and
                p["triangles"]==q["triangles"],"composed page span")
        raw=copy_verified(root,stage,"Roads/"+p["file"],p["bytes"],p["sha256"])
        g,a,m,n=decode_road(raw,*key,i)
        require((sha(g),sha(a),sha(m),n)==(q["geometrySHA256"],q["attributeSHA256"],q["materialSHA256"],p["vertices"]),
                "composed indexed exact replay")
        total+=p["triangles"]
    require(total==receipt["roadTriangles"],"composed road count")
    for prefix,field in (("Contact","contact"),("Context","context"),("Foundation","foundation")):
        copy_verified(root,stage,prefix+"/"+receipt[field+"File"],receipt[field+"Bytes"],receipt[field+"SHA256"])

def handoff_cell(key,t,receipt,source_ids,pending,retained):
    # Candidate data is intentionally separate from V15ParkingWorldEvidence.
    # An empty slot set must never become a world-qualification success.
    blockers=["runtime-admission","street-overlays","legacy-static-and-road-authority",
              "boundary-transition","parcel-envelope-and-access"]
    if pending:blockers.append("unresolved-massing")
    if retained:blockers.append("unclassified-static")
    return dict(x=key[0],z=key[1],terrainSHA256=t["sha256"],
                geometryCandidate=receipt is not None,
                roadGeometrySHA256=receipt["roadGeometrySHA256"] if receipt else None,
                contactSHA256=receipt["contactSHA256"] if receipt else None,
                foundationSHA256=receipt["foundationSHA256"] if receipt else None,
                contextSHA256=receipt["contextSHA256"] if receipt else None,
                sourceMassingIDs=sorted(source_ids|pending),
                unresolvedMassingIDs=sorted(pending),
                retainedStaticTriangles=retained,
                runtimeQualified=False,parkingQualified=False,blockers=blockers)

def publish(world,terrain,complete,foundation,delta,patch,outer,ownership,out):
    t=read(terrain/"extension.json",EXTENSION_SHA)
    c=read(complete/"complete.json",COMPLETE_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(delta/"foundation-delta.json",DELTA_SHA)
    p=read(patch/"patch.json",PATCH_SHA)
    o=read(outer/"outer-roads.json",OUTER_SHA)
    own=read(ownership/"ownership.json",OWNERSHIP_SHA)
    require(p["sourceCompleteSHA256"]==COMPLETE_SHA and p["sourceDeltaSHA256"]==DELTA_SHA
            and p["sourceExtensionSHA256"]==o["sourceExtensionSHA256"]==d["sourceExtensionSHA256"]==EXTENSION_SHA
            and own["sourceCompleteSHA256"]==COMPLETE_SHA,"shared source lineage")
    tr,cr,dr,pr,orr,ow=rows(t,"rows"),rows(c),rows(d),rows(p),rows(o),rows(own)
    keys=set(tr);new=keys-EXTENT
    require(len(keys)==110 and len(new)==29 and set(cr)==set(ow)==EXTENT and
            set(pr)==set(dr)&EXTENT and len(pr)==18 and set(orr)==new,"shared domain census")
    require(o["admittedCells"]==29 and o["reviewCells"]==0 and d["candidateGroups"]==19,"outer input admission")
    group_records={r["id"]:r for r in f["records"]}
    old_owners={r["id"] for r in own["components"]}
    new_records={r["id"]:dict(r,status="admitted-fixed-level") for r in d["records"] if r["status"]=="candidate-delta"}
    require(len(group_records)==95 and len(old_owners)==294 and not set(group_records)&set(new_records),"old ownership")
    new_owners={i for r in new_records.values() for i in r["members"]}
    require(len(new_owners)==96 and not old_owners&new_owners,"delta ownership")
    group_records.update(new_records)
    owners=old_owners|new_owners
    masses,_,membership=load_masses(world)
    require(owners<=set(masses),"combined massing identity")
    a,b,h,k=t["bounds"]
    domain=box(a*64,b*64,(h+1)*64,(k+1)*64)
    resolved,unresolved=sources_in_domain(masses,membership,domain,keys,owners)
    # Original held memberships must all be resolved by the delta, not
    # simply dropped from the original cell census.
    for key,row in ow.items():
        require(set(row["unresolvedMassingIDs"])<=new_owners,"old blocker not recovered")
    idx=read(complete/"Roads"/"indexed.json",c["roadIndexSHA256"])
    parent=read(complete/"Roads"/"curve-roads.json",c["roadParentSHA256"])
    indexes,parents=rows(idx),rows(parent)
    material=(complete/"Roads"/"materials.json").read_bytes()
    require(sha(material)==c["materialTableSHA256"] and json.loads(material)==json.loads((outer/"materials.json").read_bytes()),"shared material table")
    table=json.loads(material)
    si,raw_static=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    mp=si["materialProtocol"]
    materials=read_bytes(world/"world-static.materials.bin",mp["bytes"],mp["sha256"])
    static_geometry=np.frombuffer(raw_static,dtype="<f4").reshape(-1,3,4)
    static_materials=np.frombuffer(materials,dtype="<u2")
    static_rows={(r["x"],r["z"]):r for r in si["chunks"]}
    require(keys<=set(static_rows),"expanded static source coverage")
    require(not out.exists(),"expanded output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter();catalog=[];receipts=[];ri=[];rp=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"World";stage.mkdir()
        for name in ("Roads","Contact","Context","Foundation"):(stage/name).mkdir()
        (stage/"Roads"/"materials.json").write_bytes(material)
        temp=Path(td)/"FoundationInput";temp.mkdir()
        for key in sorted(keys,key=lambda k:(k[1],k[0])):
            terrain_row=tr[key]
            if key in pr:
                row=pr[key];receipt,index,par=row["replacement"],row["roadIndex"],row["roadParent"]
                require(row["previous"]==cr[key],"patch previous identity")
                copy_composed(patch,stage,receipt,index,par)
                totals["patchedOldCells"]+=1
            elif key in EXTENT:
                receipt,index,par=cr[key],indexes[key],parents[key]
                copy_composed(complete,stage,receipt,index,par)
                totals["unchangedOldCells"]+=1
            else:
                r=orr[key]
                source=static_rows[key]
                selected,retained,reasons=classify_static(source,static_geometry,static_materials,table)
                verify_projected_source(outer,r,source,selected)
                # Empty foundation is a valid encoded zero-span record.
                # For the new cells there is no original urban cell receipt.
                # The legacy helper's nonempty sourceUrbanCellSHA256 check
                # is supplied with the authenticated static cell hash solely
                # as an adapter sentinel; the published receipt explicitly
                # records sourceOuterStaticSHA256 instead.
                name=f"{key[0]}_{key[1]}.fnd"
                ids=dr[key]["groupIDs"] if key in dr else []
                raw=file(delta,dr[key]) if key in dr else encode(CellMesh(*key))
                v,g,air,metrics=decode(raw,key)
                (temp/name).write_bytes(raw)
                base=dict(x=key[0],z=key[1],file=name,bytes=len(raw),sha256=sha(raw),
                    terrainSHA256=terrain_row["sha256"],sourceUrbanCellSHA256=source["sha256"],
                    groupIDs=ids,visualTriangles=len(v),groundBoxes=len(g),airBoxes=len(air),**metrics)
                prepared,reason=prepare_cell(terrain,outer,temp,terrain_row,r,base,get_mask(group_records,ids,key),table)
                require(prepared is not None,"outer composition "+str(reason))
                for path,data in prepared.files.items():(stage/path).write_bytes(data)
                receipt,index,par=prepared.receipt,prepared.indexed,prepared.parent
                receipt["sourceOuterStaticSHA256"]=source["sha256"]
                totals["composedOuterCells"]+=1
            require(receipt["terrainSHA256"]==terrain_row["sha256"],"candidate terrain ancestry")
            if key in EXTENT:
                retained_count=ow[key]["retainStaticTriangles"]
            else:
                retained_count=len(retained)
            row=handoff_cell(key,terrain_row,receipt,resolved[key],unresolved[key],retained_count)
            catalog.append(row);receipts.append(receipt);ri.append(index);rp.append(par)
            for field in ("roadTriangles","contactTriangles","contextTriangles","foundationTriangles","groundBoxes","airBoxes"):
                totals[field]+=receipt[field]
            totals["unresolvedMemberships"]+=len(unresolved[key])
            totals["unresolvedCells"]+=bool(unresolved[key])
            totals["retainedStaticTriangles"]+=retained_count
        require(len(catalog)==110 and totals["patchedOldCells"]==18 and totals["unchangedOldCells"]==63
                and totals["composedOuterCells"]==29,"expanded composition census")
        pins=dict(complete=COMPLETE_SHA,terrain=EXTENSION_SHA,foundationDelta=DELTA_SHA,
                  innerPatch=PATCH_SHA,outerRoads=OUTER_SHA,ownership=OWNERSHIP_SHA)
        parent_raw=json.dumps(dict(schema="nyc-v15-expanded-road-parent.v1",status="candidate-not-active",
                                   sourcePins=pins,cells=rp),separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"expanded-parent.json").write_bytes(parent_raw)
        index_raw=json.dumps(dict(schema="nyc-v15-expanded-indexed-roads.v1",status="candidate-not-active",
                                  parentSHA256=sha(parent_raw),materialTableSHA256=sha(material),cells=ri),
                             separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"expanded-indexed.json").write_bytes(index_raw)
        result=dict(schema=SCHEMA,status="candidate-not-active",sourcePins=pins,
                    cellMeters=64,verticalDatum="NAVD88",bounds=t["bounds"],
                    totalCells=110,originalGroups=95,restoredGroups=19,combinedComponents=390,
                    unresolvedComponents=len(set().union(*unresolved.values())),
                    roadParentSHA256=sha(parent_raw),roadIndexSHA256=sha(index_raw),
                    totals=dict(totals),cells=receipts)
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"expanded-world.json").write_bytes(data)
        revision=sha(data)
        # Canonical manifest revision identifies this candidate, not the
        # live epoch or any future per-slot renderer completion evidence.
        contract=dict(schema="nyc-v15-world-handoff.v1",status="candidate-not-active",
                      worldRevision=revision,cellMeters=64,coordinateFrame="game-local-meters",
                      verticalDatum="NAVD88",bounds=t["bounds"],cells=catalog,
                      runtimeQualifiedCells=[],admittedSlots=[],canQualifyParking=False,
                      groundQuery="nyc_world_actor_ground",groundReadyCode=2,
                      staticWalkQuery="nyc_world_probe_walk",
                      limitations=["no authored fictional parcels yet","no runtime or model envelope qualification",
                                   "no parking epoch issued","no default activation or IPA"])
        payload=json.dumps(contract,separators=(",",":"),allow_nan=False).encode()
        (stage/"world-handoff.json").write_bytes(payload)
        (stage/"world-handoff.sha256").write_text(sha(payload)+"\n")
        os.rename(stage,out)
    print("PRIMARY EXPANDED WORLD "+json.dumps({k:v for k,v in result.items() if k!="cells"}))
    print("PRIMARY SHARED WORLD REVISION "+revision)
    print("PRIMARY WORLD HANDOFF SHA256 "+sha(payload))

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    for name in ("world","terrain","complete","foundation","delta","patch","outer","ownership","output"):
        parser.add_argument(name,type=Path)
    a=parser.parse_args()
    publish(a.world,a.terrain,a.complete,a.foundation,a.delta,a.patch,a.outer,a.ownership,a.output)
