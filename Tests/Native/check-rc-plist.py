#!/usr/bin/env python3
"""Check actual built metadata; no post-build stamping or fallback."""
import os,plistlib,sys
from pathlib import Path
p=Path(sys.argv[1])/"Info.plist"
info=plistlib.loads(p.read_bytes())
expected={"CFBundleIdentifier":"com.zeostudio.VeilLinkNYC.nativeRC","CFBundleShortVersionString":"0.13.0","CFBundleDisplayName":"NYC V13 RC","NYCReleaseCandidate":"V13-RC1","NYCBuildCommit":os.environ["GITHUB_SHA"]}
for k,v in expected.items():
    if info.get(k)!=v:
        raise SystemExit(f"RC Info.plist mismatch: {k}: expected {v!r}, actual {info.get(k)!r}")
assert info.get("NYCRuntimeDefault")=="legacy" and info.get("NYCRuntimeOptIn") is True,"runtime opt-in policy mismatch"
assert info.get("AVGameBypassSystemSpatialAudio") is True,"native custom spatial audio must avoid double spatialization"
assert info.get("CFBundleExecutable")=="VeilLinkNYC",info.get("CFBundleExecutable")
assert "UIInterfaceOrientationLandscapeLeft" in info.get("UISupportedInterfaceOrientations",[]),"landscape declaration missing"
assert "UIInterfaceOrientationLandscapeRight" in info.get("UISupportedInterfaceOrientations",[]),"landscape declaration missing"
assert (p.parent/"Assets.car").is_file(),"compiled icon asset catalog absent"
icons=info.get("CFBundleIcons",{}).get("CFBundlePrimaryIcon",{})
assert icons.get("CFBundleIconName")=="AppIcon" or icons.get("CFBundleIconFiles"),"primary icon not declared"
print("RC metadata and primary app icon verified:",expected)
