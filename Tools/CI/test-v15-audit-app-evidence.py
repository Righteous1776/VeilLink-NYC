#!/usr/bin/env python3
"""Verify actual tool composition on small non-executable app fixtures."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

def load(name):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

a=load("v15-audit-app-evidence")
f=load("test-v15-release-provenance")
SHA=f.COMMIT

def region_receipt(root):
    census=a.c.census(root)
    rows=[dict(path=r["path"],bytes=r["logicalBytes"],sha256=r["sha256"]) for r in census["files"]]
    return dict(schema="nyc-v15-regional-compact-candidate.v1",
                status="visual-candidate-not-active",runtimeQualifiedCells=[],
                actualIPA=False,releaseAccepted=False,memberCount=len(rows),
                members=rows,candidateBytes=sum(r["bytes"] for r in rows),
                inventorySHA256=a.pin(rows))

class AppEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=Path(self.tmp.name)
        self.app=f.fixture(self.root/"Fixture.app",platform="iPhoneSimulator")
        self.region=self.root/"region"
        self.region.mkdir()
        (self.region/"mesh.bin").write_bytes(b"terrain"*300)
        (self.region/"manifest.json").write_text("{}")

    def tearDown(self):
        self.tmp.cleanup()

    def test_actual_app_and_additive_model(self):
        receipt=region_receipt(self.region)
        report,records=a.inspect(self.app,SHA,region=self.region,region_receipt=receipt)
        self.assertEqual(report["bundlePlatform"],"iPhoneSimulator")
        self.assertEqual(report["sourceBinding"],"embedded-match")
        self.assertFalse(report["baseIsCompleteRelease"])
        self.assertEqual(report["base"]["memberCount"],5)
        o=report["overlay"]
        self.assertEqual(o["addedMembers"],2)
        self.assertEqual(o["memberCount"],7)
        self.assertEqual(o["baseMembersRemoved"],0)
        self.assertFalse(o["candidateInstalled"])
        self.assertFalse(o["releaseAccepted"])
        # Compare model against an independently copied fixture directory.
        import shutil
        copy=self.root/"copy.app"
        shutil.copytree(self.app,copy)
        shutil.copytree(self.region,copy/a.REGIONAL)
        actual=a.c.census(copy,prefix=a.PREFIX)
        self.assertEqual(actual["modeledZIP"],o["modeledZIP"])
        self.assertEqual(actual["logicalBytes"],o["logicalBytes"])
        self.assertFalse((self.app/a.REGIONAL).exists())
        self.assertEqual(set(records),{"base-size","base-provenance","base-joined","regional-size"})

    def test_exact_existing_path_and_conflicting_payload(self):
        target=self.app/a.REGIONAL
        target.mkdir(parents=True)
        (target/"mesh.bin").write_bytes((self.region/"mesh.bin").read_bytes())
        report,_=a.inspect(self.app,SHA,region=self.region,region_receipt=region_receipt(self.region))
        self.assertEqual(report["overlay"]["exactPathMatches"],1)
        self.assertEqual(report["overlay"]["addedMembers"],1)
        (target/"mesh.bin").write_bytes(b"other")
        with self.assertRaisesRegex(ValueError,"replace existing"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=region_receipt(self.region))

    def test_path_collisions(self):
        base=a.c.census(self.app)
        region=a.c.census(self.region)
        source=dict(base)
        row=dict(base["files"][0])
        for path in (a.REGIONAL, a.REGIONAL+"/mesh.bin/child", a.REGIONAL+"/MESH.BIN"):
            source["files"]=base["files"]+[dict(row,path=path)]
            with self.assertRaises(ValueError):
                a.overlay_model(source,region)
        source["files"]=base["files"]+[base["files"][0]]
        with self.assertRaises(ValueError):
            a.overlay_model(source,region)

    def test_region_receipt_and_source_binding(self):
        receipt=region_receipt(self.region)
        (self.region/"mesh.bin").write_bytes(b"different")
        with self.assertRaisesRegex(ValueError,"inventory mismatch"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=receipt)
        with self.assertRaisesRegex(ValueError,"embedded build commit"):
            a.inspect(self.app,"b"*40)
        unbound=f.fixture(self.root/"Unbound.app",embedded=None)
        with self.assertRaisesRegex(ValueError,"actual source binding"):
            a.inspect(unbound,SHA)
        with self.assertRaisesRegex(ValueError,"receipt required"):
            a.inspect(self.app,SHA,region=self.region)

    def test_predictive_generation_must_be_explicit_and_complete(self):
        import copy
        for sector,path in a.PREDICTIVE_PATHS.items():
            target=self.region/path
            target.parent.mkdir(parents=True,exist_ok=True)
            target.write_bytes((sector.encode()+b"\x00")*50)
        receipt=region_receipt(self.region)
        with self.assertRaisesRegex(ValueError,"exact five predictive"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                      require_predictive_v2=True)
        members={r["path"]:r for r in receipt["members"]}
        receipt.update(defaultActivation=False,dependencyClosureAccepted=False,
                       nativeDecoderQualified=False,baselineInventorySHA256="a"*64,
                       changedTransportMembers=sorted(a.PREDICTIVE_PATHS.values()),
                       predictiveTransportMeasurements={
                           s:dict(version=2,previousStoredBytes=members[path]["bytes"]+100,
                                  storedBytes=members[path]["bytes"],
                                  previousZIPPayloadBytes=120,newZIPPayloadBytes=20,
                                  archiveSavingsBytes=100,logicalSHA256="b"*64)
                           for s,path in a.PREDICTIVE_PATHS.items()})
        source=dict(producerRun=1,candidateArtifact=2,receiptArtifact=3)
        report,_=a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                           require_predictive_v2=True,artifact_source=source)
        self.assertEqual(report["regionEvidence"]["transportGeneration"],"NYCRPG02")
        self.assertEqual(report["regionEvidence"]["producerArchiveSavingsBytes"],500)
        self.assertEqual(report["regionEvidence"]["receiptSHA256"],a.pin(receipt))
        self.assertEqual(report["regionEvidence"]["artifactSource"],source)
        self.assertFalse(report["overlay"]["candidateInstalled"])
        for key,value in (("version",1),("storedBytes",1),("archiveSavingsBytes",99)):
            bad=copy.deepcopy(receipt)
            bad["predictiveTransportMeasurements"]["terrain"][key]=value
            with self.assertRaises(ValueError):
                a.inspect(self.app,SHA,region=self.region,region_receipt=bad,
                          require_predictive_v2=True)
        bad=copy.deepcopy(receipt)
        bad["changedTransportMembers"].pop()
        with self.assertRaisesRegex(ValueError,"replacement members"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=bad,
                      require_predictive_v2=True)

    def test_exact_embedded_membership_no_double_count(self):
        import shutil
        receipt=region_receipt(self.region)
        with self.assertRaisesRegex(ValueError,"embedded regional subtree"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                      require_installed_region=True)
        shutil.copytree(self.region,self.app/a.REGIONAL)
        report,records=a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                                 require_installed_region=True)
        self.assertTrue(report["installedRegion"]["exactSourceMembership"])
        self.assertTrue(report["installedRegion"]["bundledInSimulatorApp"])
        self.assertTrue(report["regionEvidence"]["candidateInstalled"])
        self.assertEqual(report["installedRegion"]["memberCount"],2)
        self.assertEqual(report["installedRegion"]["inventorySHA256"],receipt["inventorySHA256"])
        self.assertEqual(report["overlay"]["exactPathMatches"],2)
        self.assertEqual(report["overlay"]["addedMembers"],0)
        self.assertEqual(report["overlay"]["modeledZIP"],records["base-size"]["modeledZIP"])
        self.assertFalse(report["installedRegion"]["defaultActivation"])
        self.assertFalse(report["installedRegion"]["dependencyClosureAccepted"])
        self.assertFalse(report["actualIPA"])
        extra=self.app/a.REGIONAL/"unlisted.bin"
        extra.write_bytes(b"extra")
        with self.assertRaisesRegex(ValueError,"embedded regional subtree"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                      require_installed_region=True)
        extra.unlink()
        (self.app/a.REGIONAL/"manifest.json").unlink()
        with self.assertRaisesRegex(ValueError,"embedded regional subtree"):
            a.inspect(self.app,SHA,region=self.region,region_receipt=receipt,
                      require_installed_region=True)

    def test_actual_embedded_transport_magic(self):
        import shutil
        for sector,path in a.PREDICTIVE_PATHS.items():
            target=self.region/path
            target.parent.mkdir(parents=True,exist_ok=True)
            target.write_bytes(b"NYCRPG02"+sector.encode()*50)
        target=self.app/a.REGIONAL
        shutil.copytree(self.region,target)
        base=a.c.census(self.app,prefix=a.PREFIX)
        regional=a.c.census(self.region,prefix=a.PREFIX+a.REGIONAL+"/")
        result=a.verify_installed_region(self.app,base,regional,True)
        self.assertEqual(result["memberCount"],7)
        # An internally consistent inventory with legacy transport bytes
        # cannot be represented as an embedded predictive V2 candidate.
        for root in (self.region,target):
            (root/a.PREDICTIVE_PATHS["terrain"]).write_bytes(b"NYCRPG01"+b"legacy")
        base=a.c.census(self.app,prefix=a.PREFIX)
        regional=a.c.census(self.region,prefix=a.PREFIX+a.REGIONAL+"/")
        with self.assertRaisesRegex(ValueError,"predictive magic"):
            a.verify_installed_region(self.app,base,regional,True)

    def test_method_mismatch(self):
        base=a.c.census(self.app,level=6)
        other=a.c.census(self.region,level=9)
        with self.assertRaisesRegex(ValueError,"same ZIP"):
            a.overlay_model(base,other)

if __name__=="__main__":
    unittest.main(verbosity=2)
