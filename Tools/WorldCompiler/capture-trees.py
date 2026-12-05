import base64,hashlib,json,math,struct
from array import array
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path("Build/V8Capture").resolve()
out=Path("Build/NativeWorld").resolve()
sites=json.loads((out/"world-tree-sites.json").read_text())
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True)
    try:
        page=browser.new_page()
        page.route("http://**/*",lambda r:r.abort())
        page.route("https://**/*",lambda r:r.abort())
        page.add_script_tag(path=str(root/"trees.js"))
        print("Tree capture: generating original templates and placements",flush=True)
        meta=page.evaluate("""(sites)=>{
            globalThis.nativeTrees=globalThis.nycCaptureTrees(sites);
            const t=globalThis.nativeTrees;
            return {types:t.types.map(x=>({name:x.name,count:x.vertices.length})),count:t.placements.length,
                    mips:t.mips.map(x=>({width:x.width,height:x.height}))};
        }""",sites)
        assert meta["count"]==len(sites) and len(meta["types"])==15 and len(meta["mips"])==11
        print("Tree capture generated:",meta["count"],"placements",flush=True)
        result={"types":[],"placements":[],"mips":[]}
        for i,t in enumerate(meta["types"]):
            values=[]
            assert 0<t["count"]<=16_000_000
            for start in range(0,t["count"],120_000):
                end=min(start+120_000,t["count"])
                part=page.evaluate("([i,a,b])=>globalThis.nativeTrees.types[i].vertices.slice(a,b)",[i,start,end])
                assert len(part)==end-start
                values.extend(part)
            result["types"].append({"name":t["name"],"vertices":values})
            print("Tree template:",t["name"],len(values)//12,"vertices",flush=True)
        for i,m in enumerate(meta["mips"]):
            result["mips"].append(page.evaluate("(i)=>globalThis.nativeTrees.mips[i]",i))
        for start in range(0,meta["count"],1000):
            end=min(start+1000,meta["count"])
            part=page.evaluate("([a,b])=>globalThis.nativeTrees.placements.slice(a,b)",[start,end])
            assert len(part)==end-start
            result["placements"].extend(part)
            if start%10000==0:print("Tree placements transferred:",end,"/",meta["count"],flush=True)
    finally: browser.close()
assert len(result["types"])==15 and len(result["placements"])==len(sites)>100
def digest(b):return hashlib.sha256(b).hexdigest()
mesh=bytearray();types=[]
for t in result["types"]:
    v=t["vertices"]
    assert len(v)>0 and len(v)%36==0 and all(math.isfinite(x) for x in v)
    b=array("f",v)
    import sys
    if sys.byteorder!="little":b.byteswap()
    raw=b.tobytes()
    types.append({"name":t["name"],"offset":len(mesh),"vertices":len(v)//12})
    mesh.extend(raw)
assert len(mesh)<64*1024*1024
atlas=bytearray();mips=[]
for i,m in enumerate(result["mips"]):
    w=1024>>i
    assert w>0 and m["width"]==m["height"]==w
    b=base64.b64decode(m["data"],validate=True)
    assert len(b)==w*w*4
    mips.append({"width":w,"offset":len(atlas),"bytes":len(b)})
    atlas.extend(b)
assert len(mips)==11
placements=result["placements"]
for s,t in zip(sites,placements):
    assert len(t["matrix"])==16 and len(t["tint"])==4 and len(t["center"])==3 and len(t["types"])==3
    assert all(math.isfinite(x) for x in t["matrix"]+t["tint"]+t["center"])
    assert abs(t["matrix"][12]-s["x"])<.002 and abs(t["matrix"][14]-s["z"])<.002
    assert 0<=t["tier"]<=2 and all(0<=i<15 for i in t["types"])
poses=json.dumps(placements,separators=(",",":"),allow_nan=False).encode()
for name,data in [("trees-mesh.bin",mesh),("trees-atlas.bin",atlas),("trees-placements.json",poses)]:
    (out/name).write_bytes(data)
index={"schema":"nyc-native-trees.v1","types":types,"mips":mips,"count":len(placements),
       "sourceSitesSHA256":digest((out/"world-tree-sites.json").read_bytes()),
       "files":{n:{"bytes":len(b),"sha256":digest(b)} for n,b in [("trees-mesh.bin",mesh),("trees-atlas.bin",atlas),("trees-placements.json",poses)]},
       "provenance":json.loads((root/"trees-provenance.json").read_text())}
(out/"trees.index.json").write_text(json.dumps(index,separators=(",",":")))
print("Original trees:",len(placements),"placements",len(types),"mesh types",sum(t["vertices"]//3 for t in types),"template triangles",len(atlas),"atlas bytes",flush=True)
