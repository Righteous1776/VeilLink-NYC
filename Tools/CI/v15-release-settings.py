#!/usr/bin/env python3
"""Audit effective Xcode settings, no build/sign/archive actions.

Input is xcodebuild -showBuildSettings -json for an exact scheme/config/SDK.
The report intentionally exports only an allowlisted subset, never
environment variables, signing identity secrets or full local paths.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re

SCHEMA="nyc-v15-release-settings.v1"
ALLOWED={
    "CONFIGURATION","PRODUCT_NAME","PRODUCT_BUNDLE_IDENTIFIER","PLATFORM_NAME",
    "SDK_NAME","IPHONEOS_DEPLOYMENT_TARGET","SUPPORTED_PLATFORMS",
    "TARGETED_DEVICE_FAMILY","SWIFT_VERSION","CLANG_CXX_LANGUAGE_STANDARD",
    "SWIFT_OPTIMIZATION_LEVEL","GCC_OPTIMIZATION_LEVEL","DEAD_CODE_STRIPPING",
    "DEBUG_INFORMATION_FORMAT","COPY_PHASE_STRIP","STRIP_INSTALLED_PRODUCT",
    "STRIP_STYLE","ENABLE_TESTABILITY","GCC_GENERATE_DEBUGGING_SYMBOLS",
    "CODE_SIGNING_ALLOWED","CODE_SIGNING_REQUIRED","CODE_SIGN_STYLE",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS","NYC_BUILD_COMMIT",
    "NYC_RELEASE_CANDIDATE","MARKETING_VERSION","CURRENT_PROJECT_VERSION",
}
CORE={
    "CONFIGURATION","PRODUCT_BUNDLE_IDENTIFIER","PLATFORM_NAME",
    "IPHONEOS_DEPLOYMENT_TARGET","SWIFT_VERSION","CLANG_CXX_LANGUAGE_STANDARD",
    "SWIFT_OPTIMIZATION_LEVEL","GCC_OPTIMIZATION_LEVEL","DEAD_CODE_STRIPPING",
    "DEBUG_INFORMATION_FORMAT","ENABLE_TESTABILITY","CODE_SIGNING_ALLOWED",
}
TARGET="VeilLinkNYC"


def require(condition,message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value,sort_keys=True,separators=(",",":"),
                      ensure_ascii=False,allow_nan=False).encode()


def unique(pairs):
    result={}
    for key,value in pairs:
        require(key not in result,"duplicate setting key")
        result[key]=value
    return result


def read(path):
    path=Path(path)
    require(path.is_file() and not path.is_symlink() and
            0<path.stat().st_size<=16*1024*1024,"settings JSON extent")
    def invalid(value):
        raise ValueError("nonfinite JSON "+value)
    return json.loads(path.read_bytes(),object_pairs_hook=unique,parse_constant=invalid)


def select(payload):
    require(isinstance(payload,list) and len(payload)<=100,"Xcode settings array")
    targets=[item for item in payload if isinstance(item,dict) and item.get("target")==TARGET]
    require(len(targets)==1,"exactly one game target required")
    settings=targets[0].get("buildSettings")
    require(isinstance(settings,dict),"invalid game build settings")
    require(CORE.issubset(settings),"required settings missing: "+", ".join(sorted(CORE-set(settings))))
    result={}
    for key in sorted(ALLOWED):
        if key not in settings:
            continue
        value=settings[key]
        require(isinstance(value,str) and len(value)<=1024 and
                not any(ord(c)<32 for c in value),"invalid allowlisted setting "+key)
        result[key]=value
    return result


def audit(payload,source_commit,configuration,platform):
    require(re.fullmatch(r"[0-9a-f]{40}",source_commit) is not None,"exact source commit")
    require(configuration in ("Release","NativeRC"),"unsupported configuration")
    require(platform in ("iphoneos","iphonesimulator"),"unsupported SDK")
    s=select(payload)
    checks={}
    warnings=[]
    def check(name,ok,detail):
        checks[name]=dict(pass_=bool(ok),detail=detail)
    check("configuration",s["CONFIGURATION"]==configuration,"exact requested configuration")
    check("platform",s["PLATFORM_NAME"]==platform,"exact requested platform")
    check("deployment",s["IPHONEOS_DEPLOYMENT_TARGET"]=="15.0","preserve existing iOS floor")
    check("swiftOptimization",s["SWIFT_OPTIMIZATION_LEVEL"] in ("-O","-Osize"),
          "ordinary release optimization; no unsafe runtime alterations")
    check("cppOptimization",s["GCC_OPTIMIZATION_LEVEL"] in ("1","2","3","s","z","fast"),
          "optimized native compiler")
    check("cppStandard",s["CLANG_CXX_LANGUAGE_STANDARD"]=="c++20","preserve native C++20 ABI")
    check("deadCode",s["DEAD_CODE_STRIPPING"]=="YES","ordinary linker dead code stripping")
    check("diagnostics",s["DEBUG_INFORMATION_FORMAT"]=="dwarf-with-dsym","external symbolication available")
    check("testability",s["ENABLE_TESTABILITY"]=="NO","release is not testable build")
    check("noSigning",s["CODE_SIGNING_ALLOWED"]=="NO","audit invoked without signing")
    expected="com.zeostudio.VeilLinkNYC"+(".nativeRC" if configuration=="NativeRC" else "")
    check("bundleIdentity",s["PRODUCT_BUNDLE_IDENTIFIER"]==expected,"do not silently rename installed app")
    check("sourceCommit",s.get("NYC_BUILD_COMMIT")==source_commit,"explicit exact-source build setting")
    conditions=set(s.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS","").split())
    check("debugCondition","DEBUG" not in conditions,"no DEBUG compilation condition")
    if s.get("COPY_PHASE_STRIP")!="YES":
        warnings.append("copy-phase stripping is not enabled; review actual bundle before release")
    if s.get("STRIP_INSTALLED_PRODUCT")!="YES":
        warnings.append("installed product stripping is not enabled; review actual archive before release")
    if s.get("MARKETING_VERSION")!="0.15.0":
        warnings.append("marketing version not V15; no version freeze or identifier change performed")
    if configuration=="NativeRC" and s.get("NYC_RELEASE_CANDIDATE")!="V15-RC1":
        warnings.append("NativeRC label remains historical; Owner release identity decision open")
    return dict(schema=SCHEMA,sourceCommit=source_commit,configuration=configuration,
                platform=platform,settings=s,checks=checks,warnings=warnings,
                settingsSHA256=hashlib.sha256(canonical(s)).hexdigest(),
                passed=all(c["pass_"] for c in checks.values()),
                actualIPA=False,sourceOnly=True,releaseAccepted=False)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("settings",type=Path)
    p.add_argument("--source-commit",required=True)
    p.add_argument("--configuration",choices=["Release","NativeRC"],required=True)
    p.add_argument("--platform",choices=["iphoneos","iphonesimulator"],required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    result=audit(read(a.settings),a.source_commit,a.configuration,a.platform)
    with a.output.open("x",encoding="utf-8") as f:
        json.dump(result,f,sort_keys=True,indent=2)
        f.write("\n")
    print(json.dumps(dict(configuration=result["configuration"],platform=result["platform"],
                          passed=result["passed"],checks=result["checks"],
                          warnings=result["warnings"],actualIPA=False),sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__=="__main__":
    main()
