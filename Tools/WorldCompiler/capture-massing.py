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
        capture = page.evaluate("() => globalThis.nycCaptureMassing()")
        buckets = capture["buckets"]
        billboards = capture["billboards"]
        details = capture["details"]
        if errors:
            raise RuntimeError(errors)
        assert len(buckets) == 6 and sum(map(len, buckets)) > 1000, "original geometry unexpectedly empty"
        (root / "massing.json").write_text(json.dumps(buckets, separators=(",", ":"), allow_nan=False))
        assert 0 < len(billboards) <= 10000
        assert {b["variant"] for b in billboards} == set(range(6))
        (root / "broadway-billboards.json").write_text(json.dumps(billboards, separators=(",", ":"), allow_nan=False))
        assert 0 < len(details) <= 100000
        (root / "building-details.json").write_text(json.dumps(details,separators=(",",":"),allow_nan=False))
        print("Original block detail records:",len(details),flush=True)
        print("Original Manhattan facade boxes:", [len(b) for b in buckets], "Broadway billboards:",len(billboards),flush=True)
    finally:
        browser.close()
