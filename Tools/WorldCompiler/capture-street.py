import json
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path("Build/V8Capture").resolve()
target=root/"street.json"
tmp=root/"street.json.tmp"
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True)
    try:
        page=browser.new_page()
        page.on("console",lambda msg: print("browser:",msg.text,flush=True))
        page.route("http://**/*",lambda r:r.abort())
        page.route("https://**/*",lambda r:r.abort())
        page.add_script_tag(path=str(root/"street.js"))
        print("Street capture: generating original geometry",flush=True)
        meta=page.evaluate("""() => {
            globalThis.nativeStreetCapture=globalThis.nycCaptureStreet();
            const {triangles,templates,stats,treeSites,lamps,steam}=globalThis.nativeStreetCapture;
            return {count:triangles.length,templates:templates.map(t=>({name:t.name,bounds:t.bounds,vertices:t.vertices.length,placements:t.placements.length})),stats,treeSites,lamps,steam};
        }""")
        count=meta.pop("count")
        templates=meta.pop("templates")
        assert 0<len(templates)<=512
        assert count%11==0 and 0<count<=22_000_000
        print("Street geometry generated:",count//11,"triangles",flush=True)
        step=110_000
        with tmp.open("w") as f:
            f.write('{"triangles":[')
            for start in range(0,count,step):
                chunk=page.evaluate("([a,b])=>globalThis.nativeStreetCapture.triangles.slice(a,b)",[start,min(count,start+step)])
                assert len(chunk)==min(step,count-start)
                if start:f.write(",")
                f.write(json.dumps(chunk,separators=(",",":"),allow_nan=False)[1:-1])
                if start%(step*20)==0:print("Street transfer:",start,"/",count,flush=True)
            f.write('],"templates":[')
            for i,t in enumerate(templates):
                if i:f.write(",")
                f.write(json.dumps({"name":t["name"],"bounds":t["bounds"]},separators=(",",":"),allow_nan=False)[:-1])
                for key in ("vertices","placements"):
                    n=t[key]
                    assert 0<n<=20_000_000
                    f.write(',"'+key+'":[')
                    for start in range(0,n,step):
                        chunk=page.evaluate("([i,k,a,b])=>globalThis.nativeStreetCapture.templates[i][k].slice(a,b)",[i,key,start,min(n,start+step)])
                        assert len(chunk)==min(step,n-start)
                        if start:f.write(",")
                        f.write(json.dumps(chunk,separators=(",",":"),allow_nan=False)[1:-1])
                    f.write("]")
                f.write("}")
                if i%10==0:print("Furniture templates:",i+1,"/",len(templates),flush=True)
            f.write("],"+json.dumps(meta,separators=(",",":"),allow_nan=False)[1:])
        tmp.replace(target)
        print("Original street capture:",meta["stats"],flush=True)
    finally:
        browser.close()
        if tmp.exists():tmp.unlink()
