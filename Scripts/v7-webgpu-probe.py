#!/usr/bin/env python3
"""Local secure-context browser fixture, not a game network dependency."""
import functools,http.server,json,threading
from pathlib import Path
from playwright.sync_api import sync_playwright
out=Path("Build/V7WebGPU");out.mkdir(parents=True,exist_ok=True)
(out/"fixture.html").write_text("<!doctype html><html><body></body></html>")
handler=functools.partial(http.server.SimpleHTTPRequestHandler,directory=str(out.resolve()))
server=http.server.ThreadingHTTPServer(("127.0.0.1",0),handler)
thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
try:
    with sync_playwright() as p:
        browser=p.chromium.launch(channel="chromium",headless=True,args=["--enable-unsafe-webgpu","--enable-features=Vulkan","--use-angle=swiftshader","--use-vulkan=swiftshader","--enable-unsafe-swiftshader"])
        try:
            page=browser.new_page(viewport={"width":844,"height":390})
            page.goto(f"http://127.0.0.1:{server.server_port}/fixture.html")
            capabilities=page.evaluate("()=>({secure:isSecureContext,webgpu:!!navigator.gpu,userAgent:navigator.userAgent})")
            print("Probe environment",capabilities,flush=True)
            assert capabilities["secure"],"test must use secure context"
            page.add_script_tag(path=str(Path("Build/v7-webgpu-probe.js").resolve()))
            result=page.evaluate("()=>Promise.race([window.nycProbeWebGPU(),new Promise((_,reject)=>setTimeout(()=>reject(Error('probe timeout')),60000))])")
            result["capabilities"]=capabilities
            (out/"result.json").write_text(json.dumps(result,indent=2))
            print("WebGPU actual isolated draw/readback",result["status"],flush=True)
            if result["status"]!="PASS":raise RuntimeError(result.get("reason","no verified result"))
        except Exception as error:
            if not (out/"result.json").exists():
                (out/"result.json").write_text(json.dumps({"status":"FAIL","reason":str(error)},indent=2))
            raise
        finally:browser.close()
finally:server.shutdown();server.server_close()
