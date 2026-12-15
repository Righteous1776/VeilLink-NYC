#!/usr/bin/env python3
"""Candidate-only restaging regression; real five-sector pins are used in CI."""
import copy
import tempfile
import unittest
from pathlib import Path

import stage_v15_predictive_overlay as overlay
import stage_v15_regional_candidate as stage
import v15_predictive_page_storage as predictive
from test_v15_predictive_page_storage import compact_road


class OverlayTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.root=Path(self.temp.name)
        self.source=compact_road(self.root)
        self.before=stage.compact_replay(self.source,self.source.root)
        self.target=self.root/"candidate"
        self.receipt=predictive.build(self.source,self.target)

    def tearDown(self):
        self.temp.cleanup()

    def test_replacement_replay(self):
        result,measure=overlay.verify_replacement(
            self.source,self.target,self.receipt,self.before)
        self.assertEqual(result["logicalSHA256"],self.before["logicalSHA256"])
        self.assertEqual(result["storedBytes"],self.receipt["storedBytes"])
        self.assertEqual(measure["archiveSavingsBytes"],self.receipt["archiveSavingsBytes"])
        self.assertEqual(stage.compact_replay(self.source,self.target,allow_predictive=True),result)
        if result["storedBytes"]<self.before["storedBytes"]:
            with self.assertRaises(ValueError):
                stage.compact_replay(self.source,self.target)
        copy=stage.copy_transport(self.source,self.target,self.root/"staged",allow_predictive=True)
        self.assertEqual(copy,result)
        self.assertFalse((self.root/"staged"/"predictive-receipt.json").exists())

    def test_invalid_receipt_fields(self):
        for key,value in (("logicalSHA256","0"*64),("pages",0),
                          ("sourceManifestSHA256","0"*64),("releaseAccepted",True),
                          ("nativeDecoderQualified",True),("actualIPA",True),
                          ("runtimeQualifiedCells",["fixture"]),("archiveSavingsBytes",-1),
                          ("storedSavingsBytes",-1),("previousZIPPayloadBytes",1)):
            with self.subTest(key=key):
                bad=copy.deepcopy(self.receipt)
                bad[key]=value
                with self.assertRaises(ValueError):
                    overlay.verify_replacement(self.source,self.target,bad,self.before)

    def test_baseline_mismatch(self):
        for key,value in (("storedBytes",1),("logicalBytes",1),
                          ("logicalSHA256","0"*64),("pages",0)):
            bad=dict(self.before,**{key:value})
            with self.assertRaises(ValueError):
                overlay.verify_replacement(self.source,self.target,self.receipt,bad)

    def test_metadata_mutation(self):
        (self.target/"materials.json").write_bytes(b"modified")
        with self.assertRaises(ValueError):
            overlay.verify_replacement(self.source,self.target,self.receipt,self.before)

    def test_inventory_comparison(self):
        old=[dict(path="pages.bin",bytes=100,sha256="a"*64),
             dict(path="manifest.json",bytes=40,sha256="b"*64)]
        new=copy.deepcopy(old)
        new[0].update(bytes=70,sha256="c"*64)
        self.assertEqual(overlay.compare_members(old,new,{"pages.bin"}),["pages.bin"])
        self.assertEqual(overlay.compare_members(old,old,{"pages.bin"}),[])
        for bad in (new[:1],new+[new[0]],new+[dict(path="extra",bytes=1,sha256="d"*64)]):
            with self.assertRaises(ValueError):
                overlay.compare_members(old,bad,{"pages.bin"})
        changed=copy.deepcopy(new);changed[1]["sha256"]="e"*64
        with self.assertRaises(ValueError):
            overlay.compare_members(old,changed,{"pages.bin"})
        changed=copy.deepcopy(new);changed[0]["bytes"]=101
        with self.assertRaises(ValueError):
            overlay.compare_members(old,changed,{"pages.bin"})
        with self.assertRaises(ValueError):
            overlay.compare_members(old,new,{"missing.bin"})


if __name__=="__main__":
    unittest.main(verbosity=2)
