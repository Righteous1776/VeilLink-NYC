#!/usr/bin/env python3
"""Independent non-executable fixtures for the read-only provenance gate."""
from __future__ import annotations

import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC=importlib.util.spec_from_file_location("provenance",Path(__file__).with_name(
    "v15-release-provenance.py"))
p=importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(p)
COMMIT="a"*40
UUID=bytes.fromhex("0123456789abcdef0123456789abcdef")
ALT_UUID=bytes.fromhex("fedcba9876543210fedcba9876543210")


def image(cpu=p.CPU_ARM64, platform=p.PLAT_IOS, uuid=UUID, signature=False,
          filetype=2, endian="<", subtype=0):
    # Structural fixture, not an executable Mach-O. Never loaded or signed.
    commands=struct.pack(endian+"II16s",p.LC_UUID,24,uuid)
    commands+=struct.pack(endian+"6I",p.LC_BUILD_VERSION,24,platform,
                          0x000F0000,0x001A0000,0)
    count=2
    tail=b""
    if signature:
        commands+=struct.pack(endian+"4I",p.LC_CODE_SIGNATURE,16,
                              32+len(commands)+16,32)
        tail=b"X"*32
        count+=1
    return struct.pack(endian+"8I",0xFEEDFACF,cpu,subtype,filetype,
                       count,len(commands),0,0)+commands+tail


def fat(images, wide=False):
    stride=32 if wide else 20
    start=4096
    rows=[]
    payload=bytearray()
    for cpu,subtype,raw in images:
        offset=start+len(payload)
        rows.append(struct.pack(">IIQQII",cpu,subtype,offset,len(raw),12,0)
                    if wide else struct.pack(">5I",cpu,subtype,offset,len(raw),12))
        payload.extend(raw)
        payload.extend(bytes((-len(payload))%4096))
    header=struct.pack(">II",0xCAFEBABF if wide else 0xCAFEBABE,len(rows))+b"".join(rows)
    return header+bytes(start-len(header))+payload


def fixture(root, platform="iPhoneOS", embedded=COMMIT, signature=False):
    root.mkdir(parents=True)
    info=dict(CFBundleIdentifier="com.zeostudio.fixture",
              CFBundleExecutable="NYC",CFBundleShortVersionString="0.15.0",
              CFBundleVersion="fixture",CFBundleSupportedPlatforms=[platform],
              MinimumOSVersion="15.0")
    if embedded is not None:
        info["NYCBuildCommit"]=embedded
    (root/"Info.plist").write_bytes(plistlib.dumps(info))
    plat=p.PLAT_IOS if platform=="iPhoneOS" else p.PLAT_IOS_SIM
    (root/"NYC").write_bytes(image(platform=plat,signature=signature))
    (root/"NYC").chmod(0o755)
    (root/"City").mkdir()
    (root/"City"/"index.html").write_text("<html>offline fixture</html>")
    (root/"NativeWorld").mkdir()
    (root/"NativeWorld"/"data.bin").write_bytes(bytes(range(256))*1024)
    (root/"Notices").mkdir()
    (root/"Notices"/"Attribution.txt").write_text("Fixture notice. No actual asset license.")
    return root


class ProvenanceTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.base=Path(self.tmp.name)
        self.app=fixture(self.base/"Fixture.app")

    def tearDown(self):
        self.tmp.cleanup()

    def test_exact_inventory_and_receipt(self):
        report=p.inspect(self.app,COMMIT)
        self.assertEqual(report,p.inspect(self.app,COMMIT))
        self.assertEqual(report["memberCount"],5)
        self.assertEqual(report["sourceBinding"],"embedded-match")
        self.assertFalse(report["releaseAccepted"])
        self.assertFalse(report["actualIPA"])
        self.assertIsNone(report["signatureVerification"])
        self.assertEqual(report["images"][0]["uuid"],UUID.hex())
        expected=hashlib.sha256(p.canonical(report)).hexdigest()
        self.assertEqual(p.verify_receipt(self.app,report,expected,COMMIT),report)
        # Same-length asset mutation must fail.
        path=self.app/"NativeWorld"/"data.bin"
        raw=path.read_bytes()
        path.write_bytes(bytes([raw[0]^1])+raw[1:])
        with self.assertRaisesRegex(ValueError,"differs"):
            p.verify_receipt(self.app,report,expected,COMMIT)
        path.write_bytes(raw)
        self.assertEqual(p.verify_receipt(self.app,report,expected,COMMIT),report)

    def test_pinned_receipt_tampering_and_source_binding(self):
        report=p.inspect(self.app,COMMIT)
        expected=hashlib.sha256(p.canonical(report)).hexdigest()
        for changed in ("b"*40,"short",None):
            with self.assertRaises(ValueError):
                p.verify_receipt(self.app,report,expected,changed)
        report["logicalBytes"]+=1
        with self.assertRaisesRegex(ValueError,"receipt digest"):
            p.verify_receipt(self.app,report,expected,COMMIT)
        with self.assertRaisesRegex(ValueError,"embedded build commit"):
            p.inspect(self.app,"b"*40)
        unsigned=fixture(self.base/"Unbound.app",embedded=None)
        self.assertEqual(p.inspect(unsigned,COMMIT)["sourceBinding"],"caller-declared-only")
        with self.assertRaisesRegex(ValueError,"device/source binding"):
            p.inspect(unsigned,COMMIT,require_signed=True,expected_team="ABCDEFGHIJ")

    def test_member_add_remove_and_permission_changes(self):
        report=p.inspect(self.app,COMMIT)
        expected=hashlib.sha256(p.canonical(report)).hexdigest()
        addition=self.app/"extra.txt"
        addition.write_text("extra")
        with self.assertRaises(ValueError):
            p.verify_receipt(self.app,report,expected,COMMIT)
        addition.unlink()
        notice=self.app/"Notices"/"Attribution.txt"
        original=notice.read_bytes()
        notice.unlink()
        with self.assertRaises(ValueError):
            p.verify_receipt(self.app,report,expected,COMMIT)
        notice.write_bytes(original)
        (self.app/"NYC").chmod(0o644)
        with self.assertRaises(ValueError):
            p.verify_receipt(self.app,report,expected,COMMIT)

    def test_reject_symlinks_special_files_and_name_collisions(self):
        alias=self.app/"alias"
        alias.symlink_to(self.app/"NYC")
        with self.assertRaises(ValueError):
            p.inventory(self.app)
        alias.unlink()
        alias.symlink_to(self.app/"City",target_is_directory=True)
        with self.assertRaises(ValueError):
            p.inventory(self.app)
        alias.unlink()
        # Filesystems that disallow distinct case-insensitive names will
        # reject this at creation; on Linux our verifier must reject it.
        if not (self.app/"city").exists():
            (self.app/"city").mkdir()
            with self.assertRaisesRegex(ValueError,"collision"):
                p.inventory(self.app)
            (self.app/"city").rmdir()
        for name in ("../escape","/absolute","a//b","a\\b","a/./b",
                     "a/\x00","a/\x7f",""):
            with self.assertRaises(ValueError):
                p.normalized_path(name)

    def test_macho_thin_endian_and_universal(self):
        path=self.base/"binary"
        for endian in ("<",">"):
            raw=image(endian=endian)
            path.write_bytes(raw)
            result=p.macho(path)
            self.assertEqual(result[0]["uuid"],UUID.hex())
            self.assertEqual(result[0]["minimumOS"],0x000F0000)
        arm=image(platform=p.PLAT_IOS_SIM)
        intel=image(cpu=p.CPU_X86_64,platform=p.PLAT_IOS_SIM,uuid=ALT_UUID,
                    subtype=3)
        for wide in (False,True):
            raw=fat([(p.CPU_ARM64,0,arm),(p.CPU_X86_64,3,intel)],wide=wide)
            path.write_bytes(raw)
            self.assertEqual({x["uuid"] for x in p.macho(path)},{UUID.hex(),ALT_UUID.hex()})

    def test_malformed_macho_commands(self):
        path=self.base/"binary"
        raw=image()
        mutations=[
            (0,b"junk"),(4,struct.pack("<I",0)),
            (16,struct.pack("<I",0xFFFFFFFF)),
            (20,struct.pack("<I",0xFFFFFFFF)),
            (36,struct.pack("<I",4)),(36,struct.pack("<I",25)),
            (36,struct.pack("<I",0xFFFFFFFF)),(40,bytes(16)),
            (60,struct.pack("<I",8)),
        ]
        for offset,data in mutations:
            with self.subTest(offset=offset):
                out=bytearray(raw)
                out[offset:offset+len(data)]=data
                path.write_bytes(out)
                with self.assertRaises(ValueError):
                    p.macho(path)
        path.write_bytes(raw[:-1])
        with self.assertRaises(ValueError):
            p.macho(path)
        raw=image(signature=True)
        for offset in (88,92):
            out=bytearray(raw)
            out[offset:offset+4]=bytes(4)
            path.write_bytes(out)
            with self.assertRaises(ValueError):
                p.macho(path)

    def test_malformed_fat_slices(self):
        path=self.base/"fat"
        raw=fat([(p.CPU_ARM64,0,image()),(p.CPU_X86_64,0,
                image(cpu=p.CPU_X86_64,uuid=ALT_UUID))])
        for offset,data in [(4,struct.pack(">I",33)),
                            (8,struct.pack(">I",0)),
                            (16,struct.pack(">I",1)),
                            (20,struct.pack(">I",0xFFFFFFFF)),
                            (24,struct.pack(">I",31)),
                            (36,struct.pack(">I",4096))]:
            with self.subTest(offset=offset):
                out=bytearray(raw)
                out[offset:offset+len(data)]=data
                path.write_bytes(out)
                with self.assertRaises(ValueError):
                    p.macho(path)
        path.write_bytes(fat([(p.CPU_ARM64,0,image()),(p.CPU_ARM64,0,image())]))
        with self.assertRaises(ValueError):
            p.macho(path)

    def test_dsym_uuid_match_and_external_only(self):
        root=self.base/"Fixture.app.dSYM"
        dwarf=root/"Contents"/"Resources"/"DWARF"
        dwarf.mkdir(parents=True)
        file=dwarf/"NYC"
        file.write_bytes(image(filetype=10))
        result=p.inspect(self.app,COMMIT,dsym=root)
        self.assertEqual(result["externalDSYM"],dict(uuidMatch=True,slices=1,bundled=False))
        file.write_bytes(image(filetype=10,uuid=ALT_UUID))
        with self.assertRaisesRegex(ValueError,"UUID mismatch"):
            p.inspect(self.app,COMMIT,dsym=root)
        inside=self.app/"bad.dSYM"
        inside.mkdir()
        with self.assertRaisesRegex(ValueError,"external"):
            p.inspect(self.app,COMMIT,dsym=inside)

    def test_unsigned_and_simulator_cannot_pass_signed_gate(self):
        with self.assertRaisesRegex(ValueError,"signing team"):
            p.inspect(self.app,COMMIT,require_signed=True)
        with self.assertRaisesRegex(ValueError,"signature load"):
            p.inspect(self.app,COMMIT,require_signed=True,expected_team="ABCDEFGHIJ")
        sim=fixture(self.base/"Simulator.app",platform="iPhoneSimulator",signature=True)
        self.assertEqual(p.inspect(sim,COMMIT)["bundle"]["platform"],"iPhoneSimulator")
        with self.assertRaisesRegex(ValueError,"device/source"):
            p.inspect(sim,COMMIT,require_signed=True,expected_team="ABCDEFGHIJ")
        (self.app/"NYC").write_bytes(image(platform=p.PLAT_IOS_SIM))
        with self.assertRaisesRegex(ValueError,"platform mismatch"):
            p.inspect(self.app,COMMIT)

    def test_signature_verifier_is_required_not_inferred(self):
        (self.app/"NYC").write_bytes(image(signature=True))
        self.assertIsNone(p.inspect(self.app,COMMIT)["signatureVerification"])
        with patch.object(p,"verify_apple_signature",return_value={
                "appleStrictVerification":True,"teamIdentifier":"ABCDEFGHIJ"}) as verifier:
            result=p.inspect(self.app,COMMIT,require_signed=True,expected_team="ABCDEFGHIJ")
            verifier.assert_called_once()
            self.assertTrue(result["signatureVerification"]["appleStrictVerification"])
            self.assertFalse(result["releaseAccepted"])
            with self.assertRaisesRegex(ValueError,"team mismatch"):
                p.inspect(self.app,COMMIT,require_signed=True,expected_team="ZZZZZZZZZZ")
        with patch.object(p,"verify_apple_signature",side_effect=ValueError("signature invalid")):
            with self.assertRaisesRegex(ValueError,"signature invalid"):
                p.inspect(self.app,COMMIT,require_signed=True,expected_team="ABCDEFGHIJ")

    def test_apple_command_result_validation_with_mock(self):
        def response(code=0,stderr=b""):
            return subprocess.CompletedProcess([],code,b"",stderr)
        with patch.object(p.os.path,"isfile",return_value=True):
            runner=lambda *args,**kw:response(1)
            with self.assertRaisesRegex(ValueError,"verification failed"):
                p.verify_apple_signature(self.app,runner=runner)
            for stderr in (b"Signature=adhoc\nTeamIdentifier=ABCDEFGHIJ\n",
                           b"TeamIdentifier=not set\n",b""):
                values=iter([response(),response(stderr=stderr)])
                with self.assertRaises(ValueError):
                    p.verify_apple_signature(self.app,runner=lambda *a,**kw:next(values))
            values=iter([response(),response(stderr=b"TeamIdentifier=ABCDEFGHIJ\n")])
            self.assertEqual(p.verify_apple_signature(self.app,
                runner=lambda *a,**kw:next(values))["teamIdentifier"],"ABCDEFGHIJ")

    def test_review_flags_preserve_required_files(self):
        (self.app/"debug.swift").write_text("// fixture")
        (self.app/"test.key").write_text("not a real key")
        result=p.inspect(self.app,COMMIT)
        self.assertEqual(len(result["reviewFlags"]),2)
        self.assertTrue((self.app/"debug.swift").exists())
        self.assertTrue((self.app/"test.key").exists())
        self.assertIn("Notices/Attribution.txt",{r["path"] for r in result["members"]})

    def test_unsafe_executable_names_and_duplicate_receipt_keys(self):
        path=self.app/"Info.plist"
        info=plistlib.loads(path.read_bytes())
        for name in ("../NYC","/NYC","a/b","a\\b","..",""):
            info["CFBundleExecutable"]=name
            path.write_bytes(plistlib.dumps(info))
            with self.assertRaises(ValueError):
                p.inspect(self.app,COMMIT)
        receipt=self.base/"receipt.json"
        for raw in (b'{"a":1,"a":2}',b'{"a":NaN}'):
            receipt.write_bytes(raw)
            with self.assertRaises(ValueError):
                p.read_json(receipt)


if __name__=="__main__":
    unittest.main(verbosity=2)
