#!/usr/bin/env python3
"""Original mesh geometry capture using build-time Chromium; no render runtime."""
from importlib import import_module
transfer=import_module('scenery-transfer').transfer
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
        print("Scenery capture: generating original geometry",flush=True)
        def check_errors():
            if errors: raise RuntimeError(errors)
        capture=transfer(page,root/"scenery.json",progress=lambda msg: print(msg,flush=True),check_errors=check_errors)
        print("Original park/bridge capture:",capture["stats"],flush=True)
    finally:
        browser.close()
