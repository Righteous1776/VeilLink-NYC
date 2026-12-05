#!/usr/bin/env python3
"""Run original geometry generation in build-time Chromium, without rendering."""
import json
from pathlib import Path
from playwright.sync_api import sync_playwright
root = Path("Build/V8Capture").resolve()
with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    try:
        page = browser.new_page()
        page.set_default_timeout(180_000)
        page.route("http://**/*", lambda r: r.abort())
        page.route("https://**/*", lambda r: r.abort())
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.add_script_tag(path=str(root / "capture.js"))
        buckets = page.evaluate("() => globalThis.nycCaptureMassing()")
        if errors:
            raise RuntimeError(errors)
        assert len(buckets) == 6 and sum(map(len, buckets)) > 1000, "original geometry unexpectedly empty"
        (root / "massing.json").write_text(json.dumps(buckets, separators=(",", ":"), allow_nan=False))
        print("Original Manhattan facade boxes:", [len(b) for b in buckets], flush=True)
    finally:
        browser.close()
