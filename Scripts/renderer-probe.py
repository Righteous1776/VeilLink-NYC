#!/usr/bin/env python3
"""Real desktop GPU control test; not an iOS or game acceptance test."""
import json
from pathlib import Path
from playwright.sync_api import sync_playwright
out=Path("Build/RendererProbe")
out.mkdir(parents=True,exist_ok=True)
reports=[]
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True,args=["--use-gl=angle","--use-angle=swiftshader","--enable-unsafe-swiftshader","--disable-gpu-watchdog"])
    try:
        for name,compact,empty in [("direct-full",False,False),("compact-visible",True,False),("compact-empty",True,True)]:
            page=browser.new_page()
            page.on("console",lambda m: print("browser",m.type,m.text[:400],flush=True))
            page.set_content("<!doctype html><body></body>")
            page.add_script_tag(path=str(Path("Build/renderer-probe.js").resolve()))
            report=page.evaluate("(args)=>window.nycRendererProbe(args)",{"compactFirst":compact,"emptyFirst":empty})
            assert report["three"]=="187"
            full=[r for r in report["rows"] if r["label"].startswith("full-")]
            assert len(full)==2 and all(r["w"]==844 and r["h"]==390 and r["visiblePixels"]>0 for r in full)
            reports.append({"case":name,**report})
            (out/"report.json").write_text(json.dumps(reports,indent=2))
            print(name,json.dumps(full),flush=True)
            page.close()
    finally: browser.close()
print("All 3 independent post-processing control cases passed")
