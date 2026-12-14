"""Compare pinned frozen street overlays against the second expanded world.

A positive row means exact source/support parity in a conservative local
neighborhood. It is NOT an overlay admission, a native collision receipt,
a runtime lease, or permission to use frozen data in the new world.
"""
import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path

FROZEN={(x,z) for x in range(-4,5) for z in range(-4,5)}
EXPANDED={(x,z) for x in range(-5,6) for z in range(-5,5)}
PINS={
    "frozen-ownership.json":"d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5",
    "expanded-ownership.json":"203b27393f9d4a784a166d53408d01bde3bd92ab041cc34252db6635ce744781",
    "world-handoff.json":"dc226d52ff836999da81fff40bbdbef17b0ebf28c97518c2b259cbcb0e5b77e9",
    "alignment.json":"9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30",
    "street-mesh.json":"a3a56fb91dda28e426fc8dfababda95cb504de6713c46a6d1173619913fc9036",
    "trees.json":"ee90ad34c013ea9b21038d562dae125537b150329d9d21c0e9bff44ea8ce873d",
    "lamps.json":"1d4d5b06f317a76427aa671f309d413e49b2f0a53eeaec3753acc7ff22142f9a",
}
WORLD="c6cd4925fe751b1454635725384a1d0d4c364dd440b9ad3784cdc8805b1a479a"
SUPPORT=("terrainSHA256","sourceRoadSHA256","sourceContactSHA256")
SCENE=("foundationVisualSHA256","padVisualSHA256","sourceMassingIDs","unresolvedMassingIDs",
       "groundIDs","airIDs","legacyStaticSHA256","legacyMaterialSHA256","legacyAttributeSHA256",
       "replaceStaticRuns","retainStaticRuns","padRuns","buildingRuns","groupIDs")

def require(ok,message):
    if not ok:
        raise ValueError(message)

def load(path,digest,limit=8*1024*1024,expected_bytes=None):
    require(path.is_file() and not path.is_symlink(),"missing or unsafe "+str(path))
    size=path.stat().st_size
    require(0<size<=limit and (expected_bytes is None or size==expected_bytes),"extent "+str(path))
    raw=path.read_bytes()
    require(len(raw)==size and hashlib.sha256(raw).hexdigest()==digest,"digest "+str(path))
    return json.loads(raw)

def key(row):
    x,z=row["x"],row["z"]
    require(type(x) is int and type(z) is int,"cell coordinate")
    return x,z

def rows(records,domain):
    result={}
    for row in records:
        k=key(row)
        require(k in domain and k not in result,"cell domain or duplicate")
        result[k]=row
    require(set(result)==domain,"incomplete cell domain")
    return result

def identities(records):
    result={}
    for row in records:
        i=row["id"]
        require(type(i) is int and 0<=i<=0xffffffff and i not in result,"source identity")
        result[i]=row
    return result

def neighborhood(k):
    x,z=k
    return {(x+a,z+b) for a in (-1,0,1) for b in (-1,0,1)}

def compare(old,new,old_components,new_components):
    support={}
    scene={}
    for k in EXPANDED:
        a,b=old.get(k),new[k]
        if a is None:
            support[k]=["new-cell"]
            scene[k]=["new-cell"]
            continue
        support[k]=[f for f in SUPPORT if a[f]!=b[f]]
        scene[k]=[f for f in SCENE if a[f]!=b[f]]
        # Match complete component transforms and material records rather
        # than merely counting source IDs or comparing bounding rectangles.
        for i in set(a["airIDs"]) | set(b["airIDs"]):
            if i not in old_components or i not in new_components or old_components[i]!=new_components[i]:
                scene[k].append("component:"+str(i))
        if a["unresolvedMassingIDs"] or b["unresolvedMassingIDs"]:
            scene[k].append("unresolved-massing")
    return support,scene

def assess(k,support,scene,needs_scene):
    if k not in FROZEN:
        return "new-cell-no-frozen-overlay"
    # Require all nine cells, including neighbors touched by projected
    # footprints; boundary cells always need fresh review. Do not infer
    # that a missing neighbor is empty or extrapolate its height.
    n=neighborhood(k)
    if not n<=FROZEN:
        return "boundary-realignment"
    if any(support[q] for q in n):
        return "support-realignment"
    if needs_scene and any(scene[q] for q in n):
        return "scene-realignment"
    return "exact-local-parity-candidate"

def member_cells(raw):
    result=set()
    for pair in raw:
        require(isinstance(pair,list) and len(pair)==2 and all(type(v) is int for v in pair),
                "membership coordinate")
        k=tuple(pair)
        require(k in FROZEN and k not in result,"membership domain")
        result.add(k)
    return result

def classify_members(members,status):
    require(bool(members),"empty membership")
    reasons=sorted({status[k] for k in members if status[k]!="exact-local-parity-candidate"})
    return reasons or ["exact-local-parity-candidate"]

def center(row):
    p=row["pose"]["matrix"]
    require(len(p)==16 and all(isinstance(v,(float,int)) and math.isfinite(v) for v in p),"tree transform")
    k=math.floor(p[12]/64),math.floor(p[14]/64)
    require(k in FROZEN,"tree center")
    return k

def audit(root):
    m={name:load(root/name,digest) for name,digest in PINS.items()}
    f,e,h=(m[x] for x in ("frozen-ownership.json","expanded-ownership.json","world-handoff.json"))
    require(f["schema"]=="nyc-v15-primary-ownership.v1" and e["schema"]=="nyc-v15-expanded-ownership.v1",
            "ownership schemas")
    require(e["worldRevision"]==h["worldRevision"]==WORLD and
            e["sourceHandoffSHA256"]==PINS["world-handoff.json"] and
            not h["canQualifyParking"] and not h["runtimeQualifiedCells"] and not h["admittedSlots"],
            "expanded identity or authority")
    require(f["sourceCompleteSHA256"]==e["sourceCompleteSHA256"],"common parent")
    old,new,hand=rows(f["cells"],FROZEN),rows(e["cells"],EXPANDED),rows(h["cells"],EXPANDED)
    for k,b in new.items():
        a=hand[k]
        require(a["geometryCandidate"] and a["terrainSHA256"]==b["terrainSHA256"] and
                a["roadGeometrySHA256"]==b["sourceRoadSHA256"] and
                a["contactSHA256"]==b["sourceContactSHA256"] and
                # The handoff hashes the full foundation payload; ownership
                # hashes its visual records only. These are distinct domains.
                isinstance(a["foundationSHA256"],str) and len(a["foundationSHA256"])==64 and
                a["sourceMassingIDs"]==b["sourceMassingIDs"] and
                a["unresolvedMassingIDs"]==b["unresolvedMassingIDs"],"handoff geometry join")
    support,scene=compare(old,new,identities(f["components"]),identities(e["components"]))
    paint_status={k:assess(k,support,scene,False) for k in EXPANDED}
    solid_status={k:assess(k,support,scene,True) for k in EXPANDED}
    alignment=m["alignment.json"]
    street,trees,lamps=(m[x] for x in ("street-mesh.json","trees.json","lamps.json"))
    for pack in (alignment,street,trees,lamps):
        require(pack["status"]=="candidate-not-active" and
                pack["sourceCompleteSHA256"]==f["sourceCompleteSHA256"] and
                pack["sourceOwnershipSHA256"]==PINS["frozen-ownership.json"],"overlay ancestry")
    for pack in (street,trees,lamps):
        require(pack["sourceAlignmentSHA256"]==PINS["alignment.json"],"alignment lineage")
    require(lamps["sourceStreetMeshSHA256"]==PINS["street-mesh.json"],"lamp mesh lineage")
    paint=rows(alignment["paintCells"],FROZEN)
    furniture=rows(street["cells"],FROZEN)
    vegetation=rows(trees["cells"],FROZEN)
    def receipt(field):
        row=alignment[field]
        names={"poseReceipts":"furniture-edits.json","treeReceipts":"tree-edits.json",
               "paintReceipts":"paint-admission.json"}
        require(row["file"]==names[field],"receipt name")
        return identities(load(root/row["file"],row["sha256"],expected_bytes=row["bytes"]))
    poses=receipt("poseReceipts")
    plants=receipt("treeReceipts")
    marks=receipt("paintReceipts")
    admitted_props={}
    props=[]
    for i,row in sorted(poses.items()):
        if row["status"]!="admitted":
            require(row["status"]=="review","furniture status")
            continue
        cells=member_cells(row["visualCells"])|member_cells(row["collisionCells"])
        reasons=classify_members(cells,solid_status)
        admitted_props[i]=(cells,reasons)
        props.append(dict(id=i,cells=sorted(cells),classification=reasons))
    require(len(props)==street["admittedProps"],"furniture count")
    tree_rows=[]
    for i,row in sorted(plants.items()):
        if row["status"]!="admitted":
            require(row["status"]=="review","tree status")
            continue
        k=center(row)
        cells=member_cells(row["collisionCells"])|{k}
        require(i in vegetation[k]["poses"] and all(i in vegetation[q]["solids"] for q in member_cells(row["collisionCells"])),
                "tree membership join")
        tree_rows.append(dict(id=i,cells=sorted(cells),classification=classify_members(cells,solid_status)))
    require(len(tree_rows)==trees["admitted"],"tree count")
    mark_rows=[]
    for i,row in sorted(marks.items()):
        if row["status"]!="admitted":
            require(row["status"]=="review","paint status")
            continue
        k=key(row)
        require(k in FROZEN and row["triangles"]>0,"paint membership")
        mark_rows.append(dict(id=i,cell=k,triangles=row["triangles"],classification=[paint_status[k]]))
    require(sum(r["triangles"] for r in mark_rows)==alignment["paintTriangles"],"paint triangle count")
    require(len(mark_rows)==sum(r["fragments"] for r in paint.values()),"paint fragment count")
    light_rows=[]
    for i,row in sorted(identities(lamps["sites"]).items()):
        k=next(iter(member_cells([row["cell"]])))
        p=row["propID"]
        require(p in admitted_props and k in admitted_props[p][0],"light parent membership")
        light_rows.append(dict(id=i,propID=p,cell=k,classification=admitted_props[p][1]))
    require(len(light_rows)==lamps["admitted"],"lamp count")
    cells=[]
    for k in sorted(EXPANDED):
        cells.append(dict(x=k[0],z=k[1],supportDifferences=support[k],sceneDifferences=scene[k],
            paintClassification=paint_status[k],solidClassification=solid_status[k],
            paintTriangles=paint[k]["triangles"] if k in paint else None,
            furnitureTriangles=furniture[k]["triangles"] if k in furniture else None,
            treePoses=len(vegetation[k]["poses"]) if k in vegetation else None))
    def census(records):
        return dict(sorted(Counter("+".join(r["classification"]) for r in records).items()))
    summary=dict(cells=len(cells),newCells=len(EXPANDED-FROZEN),
        exactContactAndTerrainCells=sum(not support[k] for k in FROZEN),
        exactSceneCells=sum(not scene[k] for k in FROZEN),
        paintCells=dict(Counter(paint_status.values())),solidCells=dict(Counter(solid_status.values())),
        paint=census(mark_rows),furniture=census(props),trees=census(tree_rows),lamps=census(light_rows))
    return dict(schema="nyc-v15-expanded-overlay-reuse-audit.v1",status="diagnostic-only",
        worldRevision=WORLD,pins=PINS,summary=summary,cells=cells,paint=mark_rows,
        furniture=props,trees=tree_rows,lamps=light_rows,
        runtimeQualifiedCells=[],canQualifyParking=False,
        limitations=["strict local parity screen, not a new overlay alignment",
                     "no new-region inventory, visual/native or HDR acceptance",
                     "no reuse authorization or default activation"])

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("input",type=Path)
    parser.add_argument("output",type=Path)
    args=parser.parse_args()
    result=audit(args.input)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    with args.output.open("x") as f:
        json.dump(result,f,separators=(",",":"),sort_keys=True,allow_nan=False)
    print(json.dumps(result["summary"],indent=2,sort_keys=True))
