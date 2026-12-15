#!/usr/bin/env python3
"""Run both real read-only inventory tools against the same synthetic app."""
import importlib.util
import hashlib
from pathlib import Path
import tempfile
import unittest

def load(name):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

j=load("v15-release-inventory-join")
c=load("audit-v15-release-inputs")
f=load("test-v15-release-provenance")
SHA=f.COMMIT

def pins(a,b):
    return (hashlib.sha256(j.p.canonical(a)).hexdigest(),
            hashlib.sha256(j.p.canonical(b)).hexdigest())

class JoinTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=f.fixture(Path(self.tmp.name)/"Fixture.app")

    def tearDown(self):
        self.tmp.cleanup()

    def inputs(self):
        return c.census(self.root,prefix="Payload/Fixture.app/"),j.p.inspect(self.root,SHA)

    def test_real_inventory_join(self):
        a,b=self.inputs()
        report=j.join(a,b,*pins(a,b),SHA)
        self.assertEqual(report["memberCount"],5)
        self.assertEqual(report["logicalBytes"],a["logicalBytes"])
        self.assertEqual(report["modeledArchiveBytes"],a["modeledZIP"]["archiveBytes"])
        self.assertEqual(report["noticeCandidates"],["Notices/Attribution.txt"])
        self.assertEqual(sum(report["categoryArchiveBytes"].values())+
                         report["archiveEndBytes"],report["modeledArchiveBytes"])
        self.assertFalse(report["actualIPA"])
        self.assertFalse(report["releaseAccepted"])
        self.assertFalse(report["dependencyClosureAccepted"])
        self.assertFalse(report["noticeLicenseComplete"])

    def test_mutation_between_independent_scans(self):
        a,b=self.inputs()
        old=(self.root/"NativeWorld"/"data.bin").read_bytes()
        (self.root/"NativeWorld"/"data.bin").write_bytes(bytes([old[0]^1])+old[1:])
        changed=j.p.inspect(self.root,SHA)
        with self.assertRaisesRegex(ValueError,"changed=1"):
            j.join(a,changed,*pins(a,changed),SHA)
        (self.root/"NativeWorld"/"data.bin").write_bytes(old)
        (self.root/"new.txt").write_text("new file")
        added=j.p.inspect(self.root,SHA)
        with self.assertRaisesRegex(ValueError,"extra=1"):
            j.join(a,added,*pins(a,added),SHA)
        (self.root/"new.txt").unlink()
        (self.root/"City"/"index.html").unlink()
        missing=j.p.inspect(self.root,SHA)
        with self.assertRaisesRegex(ValueError,"missing=1"):
            j.join(a,missing,*pins(a,missing),SHA)

    def test_receipt_hash_and_census_arithmetic(self):
        a,b=self.inputs()
        ap,bp=pins(a,b)
        a["logicalBytes"]+=1
        with self.assertRaisesRegex(ValueError,"receipt hash"):
            j.join(a,b,ap,bp,SHA)
        with self.assertRaisesRegex(ValueError,"member census"):
            j.join(a,b,*pins(a,b),SHA)
        a,b=self.inputs()
        a["modeledZIP"]["archiveBytes"]+=1
        with self.assertRaisesRegex(ValueError,"ZIP arithmetic"):
            j.join(a,b,*pins(a,b),SHA)
        a,b=self.inputs()
        a["files"].append(a["files"][0])
        with self.assertRaisesRegex(ValueError,"duplicate"):
            j.join(a,b,*pins(a,b),SHA)
        a,b=self.inputs()
        b["sourceCommit"]="b"*40
        with self.assertRaisesRegex(ValueError,"schema/source"):
            j.join(a,b,*pins(a,b),SHA)

    def test_flags_and_notices_are_not_removed(self):
        (self.root/"source.swift").write_text("// fixture")
        (self.root/"debug.key").write_text("not an actual key")
        a,b=self.inputs()
        report=j.join(a,b,*pins(a,b),SHA)
        self.assertTrue(any(x["path"]=="source.swift" for x in report["reviewFlags"]))
        self.assertTrue(any(x["path"]=="debug.key" for x in report["reviewFlags"]))
        self.assertTrue((self.root/"source.swift").exists())
        self.assertTrue((self.root/"debug.key").exists())
        self.assertIn("Notices/Attribution.txt",report["noticeCandidates"])

if __name__=="__main__":
    unittest.main(verbosity=2)
