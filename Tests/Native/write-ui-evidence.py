#!/usr/bin/env python3
"""Record only a successful Xcode UI test summary from this run."""
import hashlib,json,os,plistlib
from pathlib import Path
root=Path("Build/V10UIEvidence")
data=(root/"summary.json").read_bytes()
summary=json.loads(data)
assert summary["passedTests"]>=1 and summary["failedTests"]==0,summary
app=Path("Build/V10UITestDerived/Build/Products/NativeRC-iphonesimulator/VeilLinkNYC.app")
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleIdentifier"]=="com.zeostudio.VeilLinkNYC.nativeRC"
assert info["CFBundleShortVersionString"]=="0.11.0" and info["NYCReleaseCandidate"]=="V11-RC1"
assert info["NYCBuildCommit"]==os.environ["GITHUB_SHA"]
result={"schema":1,"commit":info["NYCBuildCommit"],"candidate":info["NYCReleaseCandidate"],"configuration":"NativeRC",
        "passedTests":summary["passedTests"],"failedTests":summary["failedTests"],"summarySHA256":hashlib.sha256(data).hexdigest(),
        "scope":"simulator UI smoke; does not certify all-mode travel or physical multitouch"}
(root/"manifest.json").write_text(json.dumps(result,indent=2)+"\n")
print(result)
