#!/usr/bin/env python3
"""Pinned CC0 intake only. No runtime asset fetches or world compilation."""
import concurrent.futures as futures
import hashlib, json, re, struct, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "tevy-v1"
SITE = "https://tevy.dev"
MAX_FILE = 16 * 1024 * 1024
MAX_TOTAL = 64 * 1024 * 1024
EXPECTED = {"family-sedan","yellow-taxi","city-bus","city-bicycle","sport-motorcycle","light-helicopter","glass-bus-shelter"}

def get(url, maximum):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent":"NYC-offline-asset-intake/1.0"}), timeout=45) as res:
        if not res.geturl().startswith(SITE + "/"):
            raise ValueError("unexpected redirect")
        data = res.read(maximum + 1)
    if not data or len(data)>maximum:
        raise ValueError("download size outside bound")
    return data

def digest(data):
    return hashlib.sha256(data).hexdigest()

def inspect(data):
    if len(data)<20 or struct.unpack_from("<4sII",data)!= (b"glTF",2,len(data)):
        raise ValueError("bad GLB header")
    offset=12
    chunks=[]
    while offset<len(data):
        if offset+8>len(data): raise ValueError("short chunk header")
        n,t=struct.unpack_from("<I4s",data,offset)
        offset+=8
        if n%4 or offset+n>len(data): raise ValueError("bad chunk extent")
        chunks.append((t,data[offset:offset+n]));offset+=n
    if len(chunks)!=2 or chunks[0][0]!=b"JSON" or chunks[1][0]!=b"BIN\0":
        raise ValueError("expected embedded GLB")
    g=json.loads(chunks[0][1]);binary=chunks[1][1]
    if g["asset"]["version"]!="2.0": raise ValueError("unsupported glTF")
    for item in g.get("buffers",[])+g.get("images",[]):
        if "uri" in item: raise ValueError("external or URI dependency")
    if not g.get("buffers") or g["buffers"][0]["byteLength"]>len(binary):
        raise ValueError("bad embedded buffer")
    allowed={"EXT_meshopt_compression","KHR_mesh_quantization","KHR_texture_basisu","KHR_materials_unlit","KHR_materials_clearcoat","KHR_materials_transmission","KHR_materials_ior","KHR_materials_specular","KHR_materials_emissive_strength","KHR_materials_volume","KHR_texture_transform","EXT_texture_webp"}
    required=set(g.get("extensionsRequired",[]))
    unknown=sorted(required-allowed)
    views=g.get("bufferViews",[])
    accessors=g.get("accessors",[])
    tri=[]
    for mesh in g.get("meshes",[]):
        count=0
        for p in mesh["primitives"]:
            if p.get("mode",4)!=4: raise ValueError("nontriangle primitive")
            ix=p.get("indices",p["attributes"]["POSITION"])
            n=accessors[ix]["count"]
            if n<0 or n%3: raise ValueError("bad triangle count")
            count+=n//3
        tri.append(count)
    nodes=g.get("nodes",[])
    scene=g["scenes"][g.get("scene",0)]
    def walk(i,ancestors):
        if i in ancestors: raise ValueError("cyclic scene")
        n=nodes[i];a=ancestors|{i}
        return (tri[n["mesh"]] if "mesh" in n else 0)+sum(walk(k,a) for k in n.get("children",[]))
    total=sum(walk(i,set()) for i in scene.get("nodes",[]))
    return {"sceneTriangles":total,"uniqueMeshTriangles":sum(tri),"meshes":len(tri),"nodeNames":[n.get("name","") for n in nodes],"materials":len(g.get("materials",[])),"images":len(g.get("images",[])),"requiredExtensions":sorted(required),"unknownRequiredExtensions":unknown,"bufferViews":len(views),"meshoptViews":sum("EXT_meshopt_compression" in v.get("extensions",{}) for v in views),"animations":len(g.get("animations",[]))}

def intake():
    selection=json.loads((ROOT/"V14_BATCH13_REALISTIC_SELECTION.json").read_text())
    chosen={r["id"]:r for r in selection["records"]}
    if set(chosen)!=EXPECTED: raise ValueError("unexpected selection")
    catalog_bytes=get(SITE+"/models.json",20*1024*1024)
    catalog=json.loads(catalog_bytes)
    upstream={x["slug"]:x for x in catalog["models"] if x["slug"] in EXPECTED}
    if set(upstream)!=EXPECTED: raise ValueError("catalog candidates missing")
    tasks=[];sources=[]
    for slug in sorted(chosen):
        model=upstream[slug];selected=chosen[slug]
        if model["license"]!="CC0-1.0" or model["version"]!=1 or model.get("deprecated") or model["units"]!="meters" or model["up"]!="+Y" or model["forward"]!="+Z":
            raise ValueError("source metadata changed: "+slug)
        files={x["lod"]:x for x in model["files"]}
        if set(files)!={0,1,2}: raise ValueError("LOD set changed")
        for lod in selected["lods"]:
            x=files[lod["lod"]];path=f"/models/{slug}/v1/lod{lod['lod']}.glb"
            if x["path"]!=path or lod["url"]!=SITE+path or x["triangles"]!=lod["trianglesAdvertised"] or not re.fullmatch("[0-9a-f]{64}",x["sha256"]) or not 0<x["bytes"]<=MAX_FILE:
                raise ValueError("pinned metadata mismatch: "+path)
            tasks.append((slug,x))
        sources.append(model)
    if sum(x["bytes"] for _,x in tasks)>MAX_TOTAL: raise ValueError("intake total exceeds budget")
    OUT.mkdir(exist_ok=True)
    def download(item):
        slug,x=item;data=get(SITE+x["path"],MAX_FILE)
        if len(data)!=x["bytes"] or digest(data)!=x["sha256"]: raise ValueError("publisher checksum mismatch: "+x["path"])
        evidence=inspect(data)
        target=OUT/slug/f"lod{x['lod']}.glb";target.parent.mkdir(exist_ok=True)
        target.write_bytes(data)
        return {"slug":slug,"lod":x["lod"],"path":str(target.relative_to(OUT)),"source":SITE+x["path"],"bytes":len(data),"sha256":digest(data),"publisherTriangles":x["triangles"],"triangleCountAgrees":x["triangles"] in (evidence["sceneTriangles"],evidence["uniqueMeshTriangles"]),**evidence}
    with futures.ThreadPoolExecutor(max_workers=4) as pool:
        results=list(pool.map(download,tasks))
    if len(results)!=21: raise ValueError("incomplete download")
    (OUT/"SOURCE_CATALOG_EXCERPT.json").write_text(json.dumps({"source":SITE+"/models.json","catalogSHA256":digest(catalog_bytes),"catalogGenerated":catalog.get("generated"),"models":sources},indent=2)+"\n")
    (OUT/"LICENSE-PROVENANCE.txt").write_text("Models: CC0 1.0, as published by tevy. https://creativecommons.org/publicdomain/zero/1.0/\nCatalog: https://tevy.dev/models.json\nPublisher repository: https://github.com/iruizsalinas/tevy (website code MIT; models CC0).\nNo affiliation with MTA or NYC authorities.\n")
    (OUT/"INTAKE_MANIFEST.json").write_text(json.dumps({"status":"downloaded_hash_verified_structural_inspection","runtimeIntegrated":False,"files":results,"totalBytes":sum(x["bytes"] for x in results)},indent=2)+"\n")
    print("V14_INTAKE_VERIFIED",len(results),"files",sum(x["bytes"] for x in results),"bytes")

if __name__=="__main__":
    intake()
