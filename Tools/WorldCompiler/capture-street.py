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
        page.add_script_tag(path=str(root/"street.js"))
        result=page.evaluate("() => globalThis.nycCaptureStreet()")
        assert len(result["triangles"])%11==0
        (root/"street.json").write_text(json.dumps(result,separators=(",",":"),allow_nan=False))
        print("Original street capture:",result["stats"],flush=True)
    finally: browser.close()
