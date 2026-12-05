#!/usr/bin/env python3
"""Real desktop full city WebGL2 smoke. Not WKWebView, not native store.
Simulated host provides existing HDR bytes and scoped requests; samples
must originate from the actual V7 engine. No fake framebuffer or timer.
"""
import base64,hashlib,json,time,uuid
from pathlib import Path
from playwright.sync_api import sync_playwright
ROOT=Path.cwd();OUT=ROOT/"Build"/"V7Desktop";OUT.mkdir(parents=True,exist_ok=True)
scope={"sessionID":str(uuid.uuid4()),"generation":1,"epoch":0}
events=[];errors=[];network=[]
def read_face(source,preset,lod,face):
    assert preset in ("golden","midday","twilight","midnight") and type(lod) is int and type(face) is int and 0<=lod<6 and 0<=face<6
    return base64.b64encode((ROOT/"Assets/City/Environment"/f"{preset}-{lod}-{face}.rgba16f").read_bytes()).decode()
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True,args=["--use-gl=angle","--use-angle=swiftshader","--enable-unsafe-swiftshader","--disable-gpu-watchdog"])
    page=browser.new_page(viewport={"width":844,"height":390},device_scale_factor=1)
    page.route("http://**/*",lambda route:(network.append(route.request.url),route.abort()))
    page.route("https://**/*",lambda route:(network.append(route.request.url),route.abort()))
    page.expose_binding("nycReadFace",read_face)
    page.expose_binding("nycDesktopStage",lambda source,msg:events.append({"t":time.monotonic(),"type":msg.get("type"),"stage":msg.get("stage"),"detail":str(msg.get("detail",""))[:300]}))
    page.on("pageerror",lambda e:errors.append(str(e)[:500]))
    page.add_init_script("window.__NYC_V7_SCOPE__="+json.dumps(scope)+";"+"""
      window.__NYC_IOS_MAJOR__=26;window.__NYC_FORCE_WEBGL2__=true;window.__NYC_NATIVE_GAME_UI__=false;
      window.__NYC_PLATFORM__={schema:1,maximumFPS:60,environmentPack:true,submissionTile:64,thermalState:0,lowPowerMode:false};
      window.webkit={messageHandlers:{nycEnvironment:{postMessage:p=>window.nycReadFace(p.preset,p.lod,p.face)},
       nycCheckpoint:{postMessage:async()=>''},veillinkGame:{postMessage:p=>{window.nycDesktopStage(p);if(p.stage==='v7-first-gpu-completed')window.nycFirstFence=true;if(p.type==='nyc.failure')window.nycFailed=p.detail||'failure'}}}};
      window.__NYC_DIAGNOSTIC__=(event,detail)=>{if(/failure|error|lost/.test(event))window.nycDesktopStage({type:'diagnostic',stage:event,detail:JSON.stringify(detail).slice(0,300)});};
    """)
    proofs=[]
    try:
        page.goto((ROOT/"Assets/City/index.html").as_uri(),wait_until="domcontentloaded",timeout=120000)
        page.wait_for_function("(window.__NYC_V7_PROBE__ && window.nycFirstFence===true) || window.nycFailed",timeout=480000)
        if page.evaluate("window.nycFailed||null"):raise RuntimeError(page.evaluate("window.nycFailed"))
        for token in range(1,4):
            if token>1:page.wait_for_timeout(4500)
            request={"sessionID":scope["sessionID"],"generation":1,"lifecycleEpoch":0,"requestToken":token}
            packet=page.evaluate("r=>Promise.race([window.__NYC_V7_PROBE__(r),new Promise(resolve=>setTimeout(()=>resolve(null),90000))])",request)
            assert packet is not None, f"missing scoped packet at token {token}; last events={events[-6:]}; page errors={errors}"
            assert packet["quality"]=="original" and packet["backend"]=="webgl2" and packet["completionKind"]=="gpu-completed"
            assert packet["width"]==844 and packet["height"]==390 and packet["visualEvidence"]=="verified"
            raw=bytes(packet["rgba"]);assert len(raw)==64
            levels=[(54*raw[i]+183*raw[i+1]+19*raw[i+2])/256 for i in range(0,64,4)]
            assert max(levels)-min(levels)>=3 and max(levels)>=4
            if proofs:assert packet["completedFrames"]>proofs[-1]["completedFrames"] and packet["simulationTick"]>proofs[-1]["simulationTick"]
            (OUT/f"desktop-{token}.rgba").write_bytes(raw)
            proofs.append({k:packet[k] for k in ("viewportRevision","width","height","backend","quality","completedFrames","simulationTick","requestToken")}|{"sha256":hashlib.sha256(raw).hexdigest(),"mono":time.monotonic()})
        assert proofs[-1]["mono"]-proofs[0]["mono"]>=8
        assert not errors and not network
        page.evaluate("window.__NYC_V7_INPUT__(true)")
        running=[]
        for token in range(4,7):
            request={"sessionID":scope["sessionID"],"generation":1,"lifecycleEpoch":0,"requestToken":token}
            packet=page.evaluate("r=>Promise.race([window.__NYC_V7_PROBE__(r),new Promise(resolve=>setTimeout(()=>resolve(null),90000))])",request)
            assert packet is not None, f"missing interactive proof at {token}; last events={events[-6:]}"
            assert packet["quality"]=="original" and packet["backend"]=="webgl2" and packet["completionKind"]=="gpu-completed"
            assert packet["width"]==844 and packet["height"]==390 and packet["visualEvidence"]=="verified"
            raw=bytes(packet["rgba"]);assert len(raw)==64
            levels=[(54*raw[i]+183*raw[i+1]+19*raw[i+2])/256 for i in range(0,64,4)]
            assert max(levels)-min(levels)>=3 and max(levels)>=4
            previous=running[-1] if running else proofs[-1]
            assert packet["completedFrames"]>previous["completedFrames"] and packet["simulationTick"]>previous["simulationTick"]
            (OUT/f"interactive-{token}.rgba").write_bytes(raw)
            running.append({k:packet[k] for k in ("viewportRevision","width","height","backend","quality","completedFrames","simulationTick","requestToken")}|{"sha256":hashlib.sha256(raw).hexdigest(),"mono":time.monotonic()})
        assert not page.evaluate("window.nycFailed||null") and not errors and not network
        (OUT/"runtime-metrics.json").write_text(json.dumps(page.evaluate("window.__NYC_V7_RESOURCES__()"),indent=2))
        page.screenshot(path=str(OUT/"full-city.png"),timeout=30000)
        (OUT/"verdict.json").write_text(json.dumps({"verdict":"PASS","evidenceClass":"desktop-real-webgl2-mock-native-host","proofs":proofs,"interactiveProofs":running},indent=2))
        print("G2 desktop full city proof PASS",len(proofs),"locked and",len(running),"interactive samples",flush=True)
    except Exception as e:
        (OUT/"verdict.json").write_text(json.dumps({"verdict":"FAIL","error":str(e),"proofs":proofs},indent=2))
        try:page.screenshot(path=str(OUT/"failure.png"),timeout=10000)
        except Exception:pass
        raise
    finally:
        (OUT/"events.json").write_text(json.dumps({"events":events,"pageErrors":errors,"blockedNetworkCount":len(network)},indent=2))
        browser.close()
