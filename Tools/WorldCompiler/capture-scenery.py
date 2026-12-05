#!/usr/bin/env python3
"""Original mesh geometry capture using build-time Chromium; no render runtime."""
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
        errors=[]
        page.on("pageerror",lambda e:errors.append(str(e)))
        page.add_script_tag(path=str(root/"scenery.js"))
        capture=page.evaluate("() => globalThis.nycCaptureScenery()")
        if errors: raise RuntimeError(errors)
        assert len(capture["triangles"])%11==0
        (root/"scenery.json").write_text(json.dumps(capture,separators=(",",":"),allow_nan=False))
        print("Original park/bridge capture:",capture["stats"],flush=True)
    finally:
        browser.close()
