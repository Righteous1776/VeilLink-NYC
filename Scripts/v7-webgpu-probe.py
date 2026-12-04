#!/usr/bin/env python3
import json
from pathlib import Path
from playwright.sync_api import sync_playwright
out=Path("Build/V7WebGPU");out.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True,args=["--enable-unsafe-webgpu","--enable-features=Vulkan","--use-angle=swiftshader","--use-vulkan=swiftshader","--enable-unsafe-swiftshader"])
    try:
        page=browser.new_page()
        page.set_content("<!doctype html><html><body></body></html>")
        page.add_script_tag(path=str(Path("Build/v7-webgpu-probe.js").resolve()))
        result=page.evaluate("()=>Promise.race([window.nycProbeWebGPU(),new Promise((_,reject)=>setTimeout(()=>reject(Error('probe timeout')),60000))])")
        (out/"result.json").write_text(json.dumps(result,indent=2))
        print("WebGPU actual isolated draw/readback",result["status"],flush=True)
        if result["status"]!="PASS":raise RuntimeError(result.get("reason","no verified result"))
    finally:browser.close()
