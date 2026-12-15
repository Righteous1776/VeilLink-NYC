#!/usr/bin/env python3
"""Release settings schema, identity and negative-case regression."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec=importlib.util.spec_from_file_location("settings",Path(__file__).with_name("v15-release-settings.py"))
s=importlib.util.module_from_spec(spec)
spec.loader.exec_module(s)
SHA="1"*40

def payload(configuration="Release",platform="iphoneos"):
    return [dict(target="VeilLinkNYC",buildSettings={
        "CONFIGURATION":configuration,
        "PRODUCT_NAME":"VeilLinkNYC",
        "PRODUCT_BUNDLE_IDENTIFIER":"com.zeostudio.VeilLinkNYC"+(".nativeRC" if configuration=="NativeRC" else ""),
        "PLATFORM_NAME":platform,
        "IPHONEOS_DEPLOYMENT_TARGET":"15.0",
        "SWIFT_VERSION":"5.9",
        "CLANG_CXX_LANGUAGE_STANDARD":"c++20",
        "SWIFT_OPTIMIZATION_LEVEL":"-O",
        "GCC_OPTIMIZATION_LEVEL":"s",
        "DEAD_CODE_STRIPPING":"YES",
        "DEBUG_INFORMATION_FORMAT":"dwarf-with-dsym",
        "ENABLE_TESTABILITY":"NO",
        "CODE_SIGNING_ALLOWED":"NO",
        "NYC_BUILD_COMMIT":SHA,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS":"NYC_V8_RC" if configuration=="NativeRC" else "",
        "COPY_PHASE_STRIP":"YES",
        "STRIP_INSTALLED_PRODUCT":"YES",
        "MARKETING_VERSION":"0.15.0",
        "NYC_RELEASE_CANDIDATE":"V15-RC1",
        "PRIVATE_FIXTURE":"not exported",
    }),dict(target="UnrelatedUITests",buildSettings={"CONFIGURATION":"Debug"})]

class SettingsTests(unittest.TestCase):
    def test_config_sdk_matrix(self):
        for c in ("Release","NativeRC"):
            for sdk in ("iphoneos","iphonesimulator"):
                data=payload(c,sdk)
                report=s.audit(data,SHA,c,sdk)
                self.assertTrue(report["passed"])
                self.assertEqual(report,s.audit(data,SHA,c,sdk))
                self.assertFalse(report["releaseAccepted"])
                self.assertFalse(report["actualIPA"])
                self.assertNotIn("PRIVATE_FIXTURE",json.dumps(report))
                self.assertEqual(len(report["warnings"]),0)

    def test_bad_effective_settings(self):
        cases={
            "CONFIGURATION":("Debug","configuration"),
            "PLATFORM_NAME":("macosx","platform"),
            "IPHONEOS_DEPLOYMENT_TARGET":("17.0","deployment"),
            "SWIFT_OPTIMIZATION_LEVEL":("-Onone","swiftOptimization"),
            "GCC_OPTIMIZATION_LEVEL":("0","cppOptimization"),
            "CLANG_CXX_LANGUAGE_STANDARD":("c++14","cppStandard"),
            "DEAD_CODE_STRIPPING":("NO","deadCode"),
            "DEBUG_INFORMATION_FORMAT":("dwarf","diagnostics"),
            "ENABLE_TESTABILITY":("YES","testability"),
            "CODE_SIGNING_ALLOWED":("YES","noSigning"),
            "PRODUCT_BUNDLE_IDENTIFIER":("org.other.app","bundleIdentity"),
            "NYC_BUILD_COMMIT":("local-unrecorded","sourceCommit"),
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS":("DEBUG NYC_V8_RC","debugCondition")
        }
        for key,(bad,check) in cases.items():
            with self.subTest(key=key):
                data=payload()
                data[0]["buildSettings"][key]=bad
                report=s.audit(data,SHA,"Release","iphoneos")
                self.assertFalse(report["passed"])
                self.assertFalse(report["checks"][check]["pass_"])

    def test_target_and_schema_rejection(self):
        for data in ([],{},[{}],payload()+payload()):
            with self.assertRaises(ValueError):
                s.audit(data,SHA,"Release","iphoneos")
        for key in s.CORE:
            data=payload()
            del data[0]["buildSettings"][key]
            with self.assertRaises(ValueError):
                s.audit(data,SHA,"Release","iphoneos")
        for value in ([],True,"abc\nnext","x"*1025):
            data=payload()
            data[0]["buildSettings"]["SWIFT_VERSION"]=value
            with self.assertRaises(ValueError):
                s.audit(data,SHA,"Release","iphoneos")

    def test_historical_metadata_not_silently_changed(self):
        data=payload("NativeRC")
        data[0]["buildSettings"].update(MARKETING_VERSION="0.14.0",
            NYC_RELEASE_CANDIDATE="V14-RC1",COPY_PHASE_STRIP="NO",
            STRIP_INSTALLED_PRODUCT="NO")
        report=s.audit(data,SHA,"NativeRC","iphoneos")
        self.assertTrue(report["passed"])
        self.assertEqual(len(report["warnings"]),4)
        self.assertEqual(report["settings"]["MARKETING_VERSION"],"0.14.0")
        self.assertFalse(report["releaseAccepted"])

    def test_external_json_reader(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"settings.json"
            p.write_text(json.dumps(payload()))
            self.assertEqual(s.read(p),payload())
            for bad in ('{"a":1,"a":2}','[NaN]',''):
                p.write_text(bad)
                with self.assertRaises(ValueError):
                    s.read(p)
        for c,sdk,sha in (("Debug","iphoneos",SHA),("Release","macosx",SHA),
                          ("Release","iphoneos","local")):
            with self.assertRaises(ValueError):
                s.audit(payload(),sha,c,sdk)

if __name__=="__main__":
    unittest.main(verbosity=2)
