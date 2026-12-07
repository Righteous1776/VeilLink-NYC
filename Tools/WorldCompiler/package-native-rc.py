#!/usr/bin/env python3
"""Package a verified, unsigned physical-iOS build; never install or publish."""
import hashlib,json,os,plistlib,shutil,subprocess,sys
from pathlib import Path
app=Path(sys.argv[1]).resolve()
out=Path(sys.argv[2]).resolve()
source=Path("Build/NativeWorld").resolve()
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleIdentifier"]=="com.zeostudio.VeilLinkNYC.nativeRC", "wrong RC bundle"
assert info["CFBundleShortVersionString"]=="0.14.0", "wrong RC version"
assert info["NYCReleaseCandidate"]=="V14-RC1","wrong candidate identity"
assert info["NYCBuildCommit"]==os.environ["GITHUB_SHA"],"missing build provenance"
assert info["NYCRuntimeDefault"]=="legacy" and info["NYCRuntimeOptIn"] is True
assert "iPhoneOS" in info["CFBundleSupportedPlatforms"], "not an iOS device app"
exe=app/info["CFBundleExecutable"]
def run(*a):return subprocess.check_output(a,text=True)
assert run("xcrun","lipo","-archs",str(exe)).strip()=="arm64"
platform=run("xcrun","vtool","-show-build",str(exe))
assert "platform IOS\n" in platform or "platform IOS " in platform, platform
assert "IOSSIMULATOR" not in platform
def digest(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def inventory(root):
    files={}
    for p in root.rglob("*"):
        assert not p.is_symlink(),p
        if p.is_file():files[p.relative_to(root).as_posix()]=p
    return files
subprocess.run([sys.executable,"Tools/CI/v14-release-vehicle-packs.py","verify",str(app/"NativeWorld")],check=True)
expected=inventory(source)
bundled=inventory(app/"NativeWorld")
assert expected.keys()==bundled.keys() and len(expected)>=14,"missing or extra native assets"
assets=[]
for name,p in sorted(expected.items()):
    q=bundled[name]
    assert p.stat().st_size==q.stat().st_size and digest(p)==digest(q),name
    assets.append({"name":name,"bytes":q.stat().st_size,"sha256":digest(q)})
assert list(app.rglob("*.metallib")),"Metal shader library missing"
assert (app/"Assets.car").is_file(),"compiled app icon absent"
icon=info.get("CFBundleIcons",{}).get("CFBundlePrimaryIcon",{})
assert icon.get("CFBundleIconName")=="AppIcon" or icon.get("CFBundleIconFiles"),"primary app icon missing"
out.mkdir(parents=True,exist_ok=True)
stage=out/"stage"
if stage.exists():shutil.rmtree(stage)
payload=stage/"Payload";payload.mkdir(parents=True)
subprocess.run(["ditto",str(app),str(payload/app.name)],check=True)
ipa=out/"NYC-V14-RC1-UNSIGNED.ipa"
if ipa.exists():ipa.unlink()
subprocess.run(["ditto","-c","-k","--keepParent",str(payload),str(ipa)],check=True)
shutil.rmtree(stage)
manifest={"schema":1,"commit":run("git","rev-parse","HEAD").strip(),
 "bundleID":info["CFBundleIdentifier"],"version":info["CFBundleShortVersionString"],
 "build":info["CFBundleVersion"],"candidate":info["NYCReleaseCandidate"],"architecture":"arm64","platform":"iPhoneOS",
 "runtimeDefault":"legacy","runtimeOptIn":True,
 "signing":"unsigned; requires authorized signing before device installation",
 "validation":"build and resource integrity only; physical device not tested",
 "nativeAssets":assets,"nativeAssetBytes":sum(a["bytes"] for a in assets),
 "ipaBytes":ipa.stat().st_size,"ipaSHA256":digest(ipa)}
(out/"build-manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(json.dumps({k:v for k,v in manifest.items() if k!="nativeAssets"},indent=2))
