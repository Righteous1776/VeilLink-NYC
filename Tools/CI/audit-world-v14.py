#!/usr/bin/env python3
"""Read-only audit of already verified assets. No changes to generation inputs."""
import collections
import json
import math
import struct
import sys
import zlib
from pathlib import Path

root, output = map(Path, sys.argv[1:3])
geo_text = Path("Engine/Scene/js/nyc-geodata.js").read_text()
geo = json.JSONDecoder().raw_decode(geo_text.split("export const GEO = ", 1)[1])[0]
plaza = next(p for p in geo["plazas"] if p["name"] == "Times Square")
pad = 30
left, right = min(plaza["a"][0], plaza["b"][0])-pad, max(plaza["a"][0], plaza["b"][0])+pad
top, bottom = min(plaza["a"][1], plaza["b"][1])-pad, max(plaza["a"][1], plaza["b"][1])+pad
actor = json.loads((root/"actors.index.json").read_text())
samples = collections.defaultdict(list)
for lane in actor["lanes"]:
    n = max(1, math.ceil(lane["length"]/4))
    for i in range(n+1):
        s = lane["length"]*i/n
        x, z = lane["x"]+lane["dx"]*s, lane["z"]+lane["dz"]*s
        # Center and two inner/outer lane probes. These are diagnostic
        # offsets, not a claim about the surveyed width of every street.
        for lateral in (0.0,-1.0,1.0,-1.75,1.75):
            px,pz=x-lane["dz"]*lateral,z+lane["dx"]*lateral
            if left<=px<=right and top<=pz<=bottom:
                samples[math.floor(px/64),math.floor(pz/64)].append([px,pz,lane["id"],None,lateral])

def height_at(p, tri):
    x,z=p
    a,b,c=tri
    ux,uz=b[0]-a[0],b[2]-a[2]
    vx,vz=c[0]-a[0],c[2]-a[2]
    det=ux*vz-uz*vx
    if abs(det)<1e-8:
        return None
    dx,dz=x-a[0],z-a[2]
    u,v=(dx*vz-dz*vx)/det,(ux*dz-uz*dx)/det
    if min(u,v)<-1e-6 or u+v>1.000001:
        return None
    y=a[1]+u*(b[1]-a[1])+v*(c[1]-a[1])
    return y if -.1<=y<=.4 else None

assert height_at((.2,.2),[(0,0,0),(1,0,0),(0,0,1)])==0
assert height_at((2,2),[(0,0,0),(1,0,0),(0,0,1)]) is None
families={"road-surface","sidewalk","curb","park-paving"}
audited_packs=[]
for stem in ["world-static","world-scenery","world-terrain"]:
    meta=json.loads((root/(stem+".index.json")).read_text())
    materials=meta["materialProtocol"]["materials"]
    cell=meta["cellMeters"]
    assert meta["recordBytes"]==48 and cell in (64,256)
    audited_packs.append(stem)
    pack_samples=collections.defaultdict(list)
    for rows_in_cell in samples.values():
        for row in rows_in_cell:
            pack_samples[math.floor(row[0]/cell),math.floor(row[1]/cell)].append(row)
    with (root/(stem+".bin")).open("rb") as geom,(root/(stem+".materials.bin")).open("rb") as mats:
        for chunk in meta["chunks"]:
            key=(chunk["x"],chunk["z"])
            if key not in pack_samples: continue
            geom.seek(chunk["offset"]);g=geom.read(chunk["bytes"])
            mats.seek(chunk["offset"]//48*2);m=mats.read(chunk["count"]*2)
            assert len(g)==chunk["bytes"] and len(m)==chunk["count"]*2
            ox,oz=cell*key[0],cell*key[1]
            for i in range(chunk["count"]):
                family=materials[struct.unpack_from("<H",m,i*2)[0]]["family"]
                if family not in families: continue
                data=struct.unpack_from("<12f",g,i*48)
                tri=[(data[j]+ox,data[j+1],data[j+2]+oz) for j in (0,4,8)]
                if min(t[1] for t in tri)>.4 or max(t[1] for t in tri)<-.1: continue
                min_x,max_x=min(t[0] for t in tri),max(t[0] for t in tri)
                min_z,max_z=min(t[2] for t in tri),max(t[2] for t in tri)
                for row in pack_samples[key]:
                    if not (min_x-1e-5<=row[0]<=max_x+1e-5 and min_z-1e-5<=row[1]<=max_z+1e-5):continue
                    y=height_at(row[:2],tri)
                    if y is not None and (row[3] is None or y>row[3][0]+1e-6):
                        row[3]=(y,family,stem)
rows=[row for cell in samples.values() for row in cell]
counts=collections.Counter(row[3][1] if row[3] else "unknown" for row in rows)
by_offset={}
for offset in (0.0,-1.0,1.0,-1.75,1.75):
    by_offset[str(offset)]=dict(collections.Counter(row[3][1] if row[3] else "unknown" for row in rows if row[4]==offset))
suspect=[{"x":round(x,2),"z":round(z,2),"lane":lane,"height":surface[0],"pack":surface[2],"family":surface[1],"lateral":lateral}
         for x,z,lane,surface,lateral in rows if surface and surface[1] in {"park-paving","sidewalk","curb"}]
# Independently benchmark bounded lossless random-access blocks. All decoded
# bytes must compare equal; raw fallback when compression is not beneficial.
# 16 bytes per block is modeled index overhead, not a shipping file format.
storage=[]
for path in sorted(root.iterdir()):
    if not path.is_file(): continue
    raw=encoded=blocks=0
    with path.open("rb") as f:
        while (data:=f.read(256*1024)):
            compressed=zlib.compress(data,6)
            assert zlib.decompress(compressed)==data
            raw+=len(data);encoded+=min(len(data),len(compressed));blocks+=1
    estimate=encoded+16*blocks
    storage.append({"file":path.name,"bytes":raw,"estimatedBlockBytes":estimate,"blocks":blocks})
storage.sort(key=lambda x:x["bytes"],reverse=True)
raw=sum(r["bytes"] for r in storage)
estimate=sum(r["estimatedBlockBytes"] for r in storage)
report={"schema":1,"storage":{"rawNativeWorldBytes":raw,"estimatedBlockBytes":estimate,"files":storage,
                              "note":"Lossless byte-verified zlib trial only, not installed size or shipping codec."},
        "timesSquare":{"bounds":[left,top,right,bottom],"laneSamples":len(rows),"surfaceCounts":dict(counts),
                       "candidateCount":len(suspect),"candidates":suspect,
                       "auditedPacks":audited_packs,"surfaceCountsByLateralOffset":by_offset,
                       "note":"Topmost sampled material among four ground families in static, scenery and terrain packs. Fixed offsets are diagnostic, not surveyed lane edges. Street furniture has no material protocol. No blanket plaza conversion."},
        "transit":{"simulatedStops":len(actor.get("transitStops",[])),"verifiedMTAStops":0}}
output.parent.mkdir(parents=True,exist_ok=True)
# Acceptance for the original four audited lane IDs, at their centers.
# Outer probes can legitimately touch a curb and are still reported.
targets={1535,1536,1539,1540}
target_rows=[row for row in rows if row[2] in targets and row[4]==0.0]
remaining=[row for row in target_rows if not row[3] or row[3][1]!="road-surface"]
report["timesSquare"]["targetedRepair"]={"laneIDs":sorted(targets),"centerSamples":len(target_rows),"nonRoadCenterSamples":len(remaining),"pass":bool(target_rows) and not remaining}
output.write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps({"storage":report["storage"]|{"files":storage[:8]},"timesSquare":{"laneSamples":len(rows),"surfaceCounts":dict(counts),"candidateCount":len(suspect),"surfaceCountsByLateralOffset":by_offset},"transit":report["transit"]},indent=2))

print("V14_TARGETED_ROAD_REPAIR",json.dumps(report["timesSquare"]["targetedRepair"]))
if "--require-targeted-repair" in sys.argv:
    assert report["timesSquare"]["targetedRepair"]["pass"], "Targeted Times Square road center remains non-road"
