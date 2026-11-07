#!/usr/bin/env python3
"""Offline integrity check of unsigned iOS 15 ARM64 device IPA.
Packaging verification does not imply device installability or GPU runtime support.
"""
import hashlib
import json
import plistlib
import struct
import sys
import zipfile
from pathlib import Path, PurePosixPath

if len(sys.argv) not in (2, 3):
    raise SystemExit("Usage: verify-unsigned-device-ipa.py <ipa> [verification.json]")
ipa = Path(sys.argv[1])
root = Path.cwd()
manifest = json.loads((root / "Assets/City/manifest.json").read_text("utf-8"))
catalog = json.loads((root / "Assets/NYC/Boroughs/manifest.json").read_text("utf-8"))
prefix = "Payload/VeilLinkNYC.app/"

def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)

with zipfile.ZipFile(ipa, "r") as archive:
    names = archive.namelist()
    require(len(names) == len(set(names)), "Duplicate archive paths")
    require(archive.testzip() is None, "Corrupted archive member")
    for name in names:
        parts = PurePosixPath(name)
        require(not parts.is_absolute() and ".." not in parts.parts, "Unsafe path " + name)
    require(prefix + "Info.plist" in names, "Missing Payload app Info.plist")
    require(prefix + "VeilLinkNYC" in names, "Missing Payload executable")
    info = plistlib.loads(archive.read(prefix + "Info.plist"))
    os_version = str(info.get("MinimumOSVersion", ""))
    require(os_version.startswith("15."), "Wrong minimum iOS: " + os_version)
    require("iPhoneOS" in info.get("CFBundleSupportedPlatforms", []),
            "Not an iPhoneOS-device app")
    require(info.get("CFBundleIdentifier") == "com.zeostudio.VeilLinkNYC",
            "Unexpected bundle ID")
    executable = archive.read(prefix + "VeilLinkNYC")
    require(executable[:4] == bytes.fromhex("cffaedfe"), "Not Mach-O 64-bit")
    require(struct.unpack("<I", executable[4:8])[0] == 0x0100000c,
            "Not an ARM64 device executable")
    require(not any("_CodeSignature/" in x for x in names), "Unexpected code signature")
    require(prefix + "embedded.mobileprovision" not in names,
            "Unexpected provisioning profile")

    def verify_file(name, path, sha):
        require(name in names, "Missing IPA file: " + name)
        content = archive.read(name)
        require(content == (root / path).read_bytes(), "Resource differs: " + name)
        require(hashlib.sha256(content).hexdigest() == sha, "Resource hash wrong: " + name)
        return len(content)

    city_size = verify_file(prefix + "City/index.html", "Assets/City/index.html",
                            manifest["cityBundleSHA256"])
    require(manifest["runtimeRequiresInternet"] is False, "Runtime CDN not disabled")
    require(len(catalog["regions"]) == 5, "Five boroughs not present")
    for part in catalog["regions"]:
        verify_file(prefix + "Boroughs/" + part["id"] + ".json",
                    "Assets/NYC/Boroughs/" + part["id"] + ".json", part["sha256"])

result = {
    "status": "PASS",
    "type": "unsigned-ios15-iphoneos-ipa",
    "filename": ipa.name,
    "ipaBytes": ipa.stat().st_size,
    "ipaSHA256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
    "minimumIOS": os_version,
    "arch": "arm64",
    "bundleID": info["CFBundleIdentifier"],
    "localCityBytes": city_size,
    "localCitySHA256": manifest["cityBundleSHA256"],
    "boroughs": [x["id"] for x in catalog["regions"]],
    "signed": False,
    "installableWithoutSigning": False,
    "deviceTested": False
}
print(json.dumps(result, ensure_ascii=False, indent=2))
if len(sys.argv) == 3:
    Path(sys.argv[2]).write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
