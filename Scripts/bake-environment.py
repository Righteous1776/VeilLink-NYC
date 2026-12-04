#!/usr/bin/env python3
"""Generate real HDR output on a desktop browser, never placeholder data."""
import base64,hashlib,json,struct
from pathlib import Path
from playwright.sync_api import sync_playwright
ROOT=Path.cwd()
OUT=ROOT/"Build"/"Environment"
PRESETS=("golden","midday","twilight","midnight")
def sha(b): return hashlib.sha256(b).hexdigest()
def main():
    OUT.mkdir(parents=True,exist_ok=True)
    (OUT/"manifest.json").unlink(missing_ok=True)
    manifest={"schema":1,"three":"187","format":"rgba16f-le","orientation":"webgl-render-target",
              "cubeSize":256,"mipLevels":6,"ggxSamples":256,"files":{},
              "lightingSHA256":sha((ROOT/"Engine/Scene/js/lighting.js").read_bytes()),
              "lockSHA256":sha((ROOT/"package-lock.json").read_bytes())}
    with sync_playwright() as p:
        browser=p.chromium.launch(headless=True,args=["--use-gl=angle","--use-angle=swiftshader",
            "--enable-unsafe-swiftshader","--disable-gpu-watchdog"])
        try:
            for preset in PRESETS:
                page=browser.new_page()
                page.on("console",lambda m: print("browser",m.type,m.text[:400],flush=True))
                page.set_content("<!doctype html><html><body></body></html>")
                page.add_script_tag(path=str(ROOT/"Build/environment-baker.js"))
                print("Baking",preset,flush=True)
                result=page.evaluate("(preset)=>window.nycBakeEnvironment(preset)",preset)
                page.close()
                assert result["three"]=="187" and result["preset"]==preset and len(result["entries"])==36
                seen=set()
                nonzero=0
                for item in result["entries"]:
                    lod,face,size=item["lod"],item["face"],item["size"]
                    assert 0<=lod<6 and 0<=face<6 and size==256>>lod and (lod,face) not in seen
                    seen.add((lod,face))
                    raw=base64.b64decode(item["data"],validate=True)
                    assert len(raw)==size*size*8
                    for i,(bits,) in enumerate(struct.iter_unpack("<H",raw)):
                        assert bits&0x7c00!=0x7c00
                        if i%4!=3 and bits&0x7fff: nonzero+=1
                    name=f"{preset}-{lod}-{face}.rgba16f"
                    (OUT/name).write_bytes(raw)
                    manifest["files"][name]={"bytes":len(raw),"sha256":sha(raw)}
                assert nonzero>0
                print(preset,"36 HDR face/mip entries verified",flush=True)
            # Reopen production loader in a separate context; roundtrip exact source HDR.
            def read_pack(preset):
                entries=[]
                for lod in range(6):
                    for face in range(6):
                        raw=(OUT/f"{preset}-{lod}-{face}.rgba16f").read_bytes()
                        entries.append({"lod":lod,"face":face,"size":256>>lod,"data":base64.b64encode(raw).decode("ascii")})
                return {"preset":preset,"entries":entries}
            for pair in (("golden","midday"),("twilight","midnight")):
                page=browser.new_page()
                page.set_content("<!doctype html><html><body></body></html>")
                page.add_script_tag(path=str(ROOT/"Build/environment-baker.js"))
                result=page.evaluate("packs=>window.nycVerifyEnvironmentUpload(...packs)",[read_pack(preset) for preset in pair])
                page.close()
                assert result["checked"]==4193280 and result["disposed"] is True, result
                print("Production HDR loader roundtrip",pair,result,flush=True)
        finally: browser.close()
    assert len(manifest["files"])==144
    (OUT/"manifest.json").write_text(json.dumps(manifest,sort_keys=True,indent=2)+"\n")
    print("HDR pack bytes",sum(x["bytes"] for x in manifest["files"].values()),flush=True)
if __name__=="__main__": main()
