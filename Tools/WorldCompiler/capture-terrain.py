"""Capture original terrain and land use without a monolithic geometry IPC."""
import json
from importlib import import_module
from pathlib import Path
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright

transfer = import_module("scenery-transfer").transfer
root = Path("Build/V8Capture").resolve()
with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    try:
        page = browser.new_page()
        page.route("http://**/*", lambda r: r.abort())
        page.route("https://**/*", lambda r: r.abort())
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        def check_errors():
            if errors:
                raise RuntimeError(errors)
        page.add_script_tag(path=str(root / "terrain.js"))
        print("Terrain capture: generating original geometry", flush=True)
        # Stage both files before publication. The compiler runs only if this
        # process succeeds; do not replace either old file on capture failure.
        with TemporaryDirectory(dir=root, prefix=".terrain-") as d:
            stage = Path(d)
            header = transfer(page, stage / "terrain.json", kind="terrain",
                              progress=lambda msg: print(msg, flush=True),
                              check_errors=check_errors)
            land_use = page.evaluate("() => globalThis.nycCaptureLandUse()")
            (stage / "land-use.json").write_text(
                json.dumps(land_use, separators=(",", ":"), allow_nan=False),
                encoding="utf-8")
            check_errors()
            (stage / "land-use.json").replace(root / "land-use.json")
            (stage / "terrain.json").replace(root / "terrain.json")
        print("Original outer terrain and special landmarks:", header["stats"], flush=True)
    finally:
        browser.close()
