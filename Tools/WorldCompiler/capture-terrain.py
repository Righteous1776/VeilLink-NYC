import json
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path("Build/V8Capture").resolve()
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True)
    try:
        page=browser.new_page()
        page.route("http://**/*",lambda r:r.abort())
        page.route("https://**/*",lambda r:r.abort())
        page.add_script_tag(path=str(root/"terrain.js"))
        result=page.evaluate("() => globalThis.nycCaptureTerrain()")
        assert len(result["triangles"])%11==0
        land_use=page.evaluate("() => globalThis.nycCaptureLandUse()")
        (root/"land-use.json").write_text(json.dumps(land_use,separators=(",",":"),allow_nan=False))
        (root/"terrain.json").write_text(json.dumps(result,separators=(",",":"),allow_nan=False))
        print("Original outer terrain and special landmarks:",result["stats"],flush=True)
    finally: browser.close()
