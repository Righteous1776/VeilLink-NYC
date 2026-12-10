#!/usr/bin/env python3
"""Stage two source-pinned static props into the existing interior vertex ABI."""
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

PINS={
    "checkout-counter":"ff14ef70d30827703197525d0917a03e88b2cff07de6559e04b99f77cb21bd92",
    "espresso-machine":"b306a8822cbe9ef4017a9007906843e89586aacd6824324103317428defd991d",
}
def check(ok,message):
    if not ok:
        raise ValueError(message)
def sha(b):
    return hashlib.sha256(b).hexdigest()
def checked(p,expected,cap):
    check(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<=cap,"file extent "+str(p))
    b=p.read_bytes()
    check(sha(b)==expected,"digest "+str(p))
    return b
def mul(a,b):
    return [sum(a[k*4+r]*b[c*4+k] for k in range(4)) for c in range(4) for r in range(4)]
def local(n):
    if "matrix" in n:
        return n["matrix"]
    x,y,z,w=n.get("rotation",[0,0,0,1])
    a,b,c=n.get("scale",[1,1,1])
    t=n.get("translation",[0,0,0])
    return [a*(1-2*(y*y+z*z)),a*2*(x*y+w*z),a*2*(x*z-w*y),0,
            b*2*(x*y-w*z),b*(1-2*(x*x+z*z)),b*2*(y*z+w*x),0,
            c*2*(x*z+w*y),c*2*(y*z-w*x),c*(1-2*(x*x+y*y)),0,*t,1]
def cross(a,b):
    return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
def normal(m,n):
    a,b,c=m[:3],m[4:7],m[8:11]
    x,y,z=cross(b,c),cross(c,a),cross(a,b)
    det=sum(a[i]*x[i] for i in range(3))
    check(abs(det)>1e-15,"singular normal transform")
    p=[(x[i]*n[0]+y[i]*n[1]+z[i]*n[2])/det for i in range(3)]
    length=math.sqrt(sum(v*v for v in p))
    check(length>1e-10 and math.isfinite(length),"normal extent")
    return [v/length for v in p]
CARE_IDS={"first-aid-kit","hospital-corridor-end-doors","hospital-corridor-straight","hospital-ward"}
def source_pins(ids):
    lock=json.loads(Path(__file__).with_name("v15-scenes-lock.json").read_text())
    pins={a["path"].split("/")[0]:a["sha256"] for archive in lock["archives"]
          for a in archive["assets"] if a["path"].endswith("/lod0.glb") and a["path"].split("/")[0] in ids}
    check(set(pins)==ids,"complete locked source IDs")
    return pins
def stage(root,out,profile="retail"):
    check(profile in ("retail","care","aid","civic"),"profile")
    pins=source_pins(set(PINS) if profile=="retail" else {"first-aid-kit"} if profile=="aid" else {"basketball-court","roadside-diner"} if profile=="civic" else CARE_IDS)
    report=json.loads((root/"CONVERSION_MANIFEST.json").read_text())
    gpu=json.loads((root/"GPU/GPU_TEXTURE_MANIFEST.json").read_text())
    textures={t["sourceSHA256"]:t for t in gpu["textures"]}
    out.mkdir(parents=True,exist_ok=False)
    (out/"GPU").mkdir()
    selected={}
    rows=[]
    for name,pin in pins.items():
        record=next(x for x in report["records"] if x["id"]==name and x["lod"]==0)
        check(record["sourceSHA256"]==pin,"source pin")
        j=json.loads(checked(root/name/"lod0.json",record["indexSHA256"],4*1024*1024))
        raw=checked(root/name/"lod0.meshbin",record["geometrySHA256"],64*1024*1024)
        check(j["sourceSHA256"]==pin and j["triangles"]==record["triangles"],"source identity")
        def stream(index,v):
            s=j["streams"][index]
            check(0<=v<s["count"],"stream index")
            return struct.unpack_from("<"+("I" if s["format"]=="uint32" else "f")*s["components"],raw,s["offset"]+v*s["components"]*4)
        def binding(value):
            if value is None:
                return None
            check(value.get("texCoord",0)==0 and not value.get("extensions"),"unsupported UV")
            tx=j["textures"][value["index"]]
            image=tx.get("extensions",{}).get("KHR_texture_basisu",{}).get("source",tx.get("source"))
            key=j["images"][image]["sha256"]
            t=textures[key]
            if key not in selected:
                data=checked(root/"GPU"/t["path"],t["sha256"],32*1024*1024)
                check(len(data)==t["bytes"],"GPU extent")
                (out/"GPU"/t["path"]).write_bytes(data)
                selected[key]=t
            return key
        materials=[]
        for m in j["materials"]+[{}]:
            p=m.get("pbrMetallicRoughness",{})
            ext=m.get("extensions",{})
            known={"KHR_materials_emissive_strength","KHR_materials_transmission","KHR_materials_ior",
                   "KHR_materials_clearcoat","KHR_materials_specular","KHR_materials_anisotropy",
                   "KHR_materials_sheen","KHR_materials_volume","KHR_materials_unlit",
                   "KHR_materials_iridescence","KHR_materials_dispersion"}
            check(set(ext)<=known,"unsupported material "+str(sorted(ext)))
            approximated=set(ext)-{"KHR_materials_emissive_strength","KHR_materials_transmission"}
            if approximated:
                print("V15_RETAIL_MATERIAL_APPROXIMATION",name,sorted(approximated),flush=True)
            maps=[binding(p.get("baseColorTexture")),binding(m.get("normalTexture")),binding(p.get("metallicRoughnessTexture"))]
            check(m.get("alphaMode","OPAQUE") in ("OPAQUE","BLEND"),"unsupported alpha "+name)
            materials.append({"color":p.get("baseColorFactor",[1,1,1,1]),
                "roughness":p.get("roughnessFactor",1),"metallic":p.get("metallicFactor",1),
                "emission":m.get("emissiveFactor",[0,0,0]),
                "strength":ext.get("KHR_materials_emissive_strength",{}).get("emissiveStrength",1),
                "transmission":ext.get("KHR_materials_transmission",{}).get("transmissionFactor",0),
                "blend":m.get("alphaMode")=="BLEND","maps":maps,"sourceExtensions":ext})
        geometry=bytearray()
        parts=[]
        lo=[math.inf]*3
        hi=[-math.inf]*3
        def visit(i,parent):
            n=j["nodes"][i]
            matrix=mul(parent,local(n))
            if "mesh" in n:
                for p in j["meshes"][n["mesh"]]["primitives"]:
                    first=len(geometry)//32
                    attrs=p["attributes"]
                    for v in range(p["indexCount"]):
                        index=stream(p["index"],v)[0] if p["index"] is not None else v
                        xyz=stream(attrs["POSITION"],index)
                        pos=[sum(matrix[c*4+r]*xyz[c] for c in range(3))+matrix[12+r] for r in range(3)]
                        norm=normal(matrix,stream(attrs["NORMAL"],index))
                        uv=stream(attrs["TEXCOORD_0"],index) if "TEXCOORD_0" in attrs else (0,0)
                        check(all(math.isfinite(x) for x in pos+norm+list(uv)),"nonfinite vertex")
                        for k in range(3):
                            lo[k]=min(lo[k],pos[k]);hi[k]=max(hi[k],pos[k])
                        geometry.extend(struct.pack("<8f",*pos,*norm,*uv))
                    parts.append({"first":first,"count":p["indexCount"],"material":p["material"] if p["material"] is not None else len(materials)-1,"node":n.get("name","")})
            for child in n.get("children",[]):
                visit(child,matrix)
        for i in j["sceneRoots"]:
            visit(i,[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])
        check(len(geometry)==j["triangles"]*3*32 and len(geometry)<=12*1024*1024,"geometry extent")
        check(all(0.01<hi[i]-lo[i]<(64 if profile=="civic" else 20) for i in range(3)),"source bounds "+name+" "+str((lo,hi)))
        path=name+".meshbin"
        (out/path).write_bytes(geometry)
        rows.append({"id":name,"sourceSHA256":pin,"path":path,"sha256":sha(geometry),"bytes":len(geometry),
                     "vertices":len(geometry)//32,"min":lo,"max":hi,"parts":parts,"materials":materials})
    check(sum(t["bytes"] for t in selected.values())+sum(r["bytes"] for r in rows)<=(48 if profile=="retail" else 96)*1024*1024,"pack budget")
    gpu["textures"]=list(selected.values())
    (out/"GPU/GPU_TEXTURE_MANIFEST.json").write_text(json.dumps(gpu))
    (out/"PROPS.json").write_text(json.dumps({"schema":1,"sourceRun":48213389101,"rows":rows}))
    print("V15_RETAIL_SOURCE_PROPS PASS",[(x["id"],x["vertices"]//3,x["min"],x["max"]) for x in rows])
if __name__=="__main__":
    stage(Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3] if len(sys.argv)>3 else "retail")
