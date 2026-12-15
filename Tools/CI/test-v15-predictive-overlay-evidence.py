#!/usr/bin/env python3
"""Check historical-vs-candidate model using separate fixture directories."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
import copy

def load(name):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

e=load("v15-predictive-overlay-evidence")
f=load("test-v15-release-provenance")
a=e.app

class ComparisonTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.root=Path(self.tmp.name)
        self.application=f.fixture(self.root/"Fixture.app",platform="iPhoneSimulator")
        self.old=self.root/"old"
        self.new=self.root/"new"
        for root in (self.old,self.new):
            root.mkdir()
            (root/"manifest.json").write_text("{}")
            for path in e.PATHS:
                dest=root/path
                dest.parent.mkdir(parents=True,exist_ok=True)
                dest.write_bytes(bytes(range(256))*(100 if root==self.old else 40))
        self.base=a.c.census(self.application,prefix=a.PREFIX)
        self.provenance=a.p.inspect(self.application,f.COMMIT)
        self.joined=a.j.join(self.base,self.provenance,a.pin(self.base),a.pin(self.provenance),f.COMMIT)
        prefix=a.PREFIX+a.REGIONAL+"/"
        self.before=a.c.census(self.old,prefix=prefix)
        self.after=a.c.census(self.new,prefix=prefix)
        self.summary=dict(base=self.joined,sourceCommit=f.COMMIT,sourceBinding="embedded-match",
                          bundlePlatform="iPhoneSimulator",baseIsCompleteRelease=False,
                          actualIPA=False,releaseAccepted=False,
                          overlay=a.overlay_model(self.base,self.before))
        def members(census):
            return [dict(path=r["path"],bytes=r["logicalBytes"],sha256=r["sha256"])
                    for r in census["files"]]
        rows=members(self.after)
        self.receipt=dict(schema="nyc-v15-regional-compact-candidate.v1",
                          status="visual-candidate-not-active",runtimeQualifiedCells=[],
                          actualIPA=False,releaseAccepted=False,memberCount=len(rows),
                          members=rows,candidateBytes=sum(r["bytes"] for r in rows),
                          inventorySHA256=a.pin(rows),
                          baselineInventorySHA256=a.pin(members(self.before)),
                          defaultActivation=False,nativeDecoderQualified=False,
                          dependencyClosureAccepted=False,changedTransportMembers=sorted(e.PATHS),
                          predictiveTransportMeasurements={})
        before={r["path"]:r for r in self.before["files"]}
        after={r["path"]:r for r in self.after["files"]}
        for path in e.PATHS:
            sector="terrain" if path.startswith("Terrain/") else path.split("/")[1]
            old,new=before[path],after[path]
            self.receipt["predictiveTransportMeasurements"][sector]=dict(
                previousStoredBytes=old["logicalBytes"],storedBytes=new["logicalBytes"],
                previousZIPPayloadBytes=old["modeledPayloadBytes"],
                newZIPPayloadBytes=new["modeledPayloadBytes"],
                archiveSavingsBytes=old["modeledPayloadBytes"]-new["modeledPayloadBytes"])

    def tearDown(self):
        self.tmp.cleanup()

    def compare(self,**kwargs):
        args=dict(base=self.base,provenance=self.provenance,joined=self.joined,
                  summary=self.summary,old=self.before,new=self.after,receipt=self.receipt,
                  source=f.COMMIT)
        args.update(kwargs)
        return e.compare(**args)

    def test_exact_paired_overlay(self):
        report=self.compare()
        self.assertGreater(report["archiveSavingsBytes"],0)
        self.assertEqual(report["unchangedRegionMembers"],1)
        self.assertEqual(report["current"]["memberCount"],report["previous"]["memberCount"])
        self.assertFalse(report["newAppMeasured"])
        self.assertFalse(report["actualIPA"])
        self.assertFalse(report["releaseAccepted"])

    def test_historical_receipt_mismatch(self):
        for key,value in (("sourceCommit","b"*40),("baseIsCompleteRelease",True),
                          ("actualIPA",True),("sourceBinding","unbound")):
            with self.assertRaises(ValueError):
                self.compare(summary=dict(self.summary,**{key:value}))
        changed=copy.deepcopy(self.summary)
        changed["overlay"]["modeledZIP"]["archiveBytes"]+=1
        with self.assertRaises(ValueError):
            self.compare(summary=changed)

    def test_scope_and_measurement_mismatch(self):
        for key,value in (("defaultActivation",True),("nativeDecoderQualified",True),
                          ("dependencyClosureAccepted",True),("changedTransportMembers",[])):
            with self.assertRaises(ValueError):
                self.compare(receipt=dict(self.receipt,**{key:value}))
        changed=copy.deepcopy(self.receipt)
        changed["predictiveTransportMeasurements"]["terrain"]["archiveSavingsBytes"]+=1
        with self.assertRaises(ValueError):
            self.compare(receipt=changed)

    def test_method_mismatch(self):
        with self.assertRaises(ValueError):
            self.compare(new=dict(self.after,zlibVersion="different"))

if __name__=="__main__":
    unittest.main(verbosity=2)
