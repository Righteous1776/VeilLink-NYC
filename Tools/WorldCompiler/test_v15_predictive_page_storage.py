#!/usr/bin/env python3
"""Independent predictive transport container and cross-language fixtures."""
import argparse
from dataclasses import replace
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import v15_regional_page_storage as base
import v15_geometry_codec_lab as lab
import v15_predictive_page_storage as new
from test_v15_regional_page_storage import make_page, fake_source, fixture_pages
from test_v15_regional_terrain_storage import fixture as terrain_fixture
from v15_regional_terrain_storage import open_terrain


def compact_road(root):
    source=fake_source(root/"raw",fixture_pages())
    base.build(source,root/"previous")
    pin=(source.digest,base.sha(source.verification),len(source.pages),source.size)
    return base.open_source(root/"previous","se",pin,raw_payload=False)


def forced_candidate(source,destination):
    """Exercise both new modes even if the adaptive selector prefers V1."""
    destination.mkdir()
    for name,data in source.metadata:
        (destination/name).write_bytes(data)
    previous=base.Reader(source.root/source.payload_name,source)
    payloads=[]
    rows=[]
    cursor=base.HEADER.size+len(source.pages)*base.ENTRY.size
    with previous.path.open("rb") as stream:
        for i,page in enumerate(source.pages):
            raw=previous.read(stream,page)
            mode=new.DELTA if i%2==0 else new.INDEX
            transformed=lab.predict(raw,lab.DELTA if mode==new.DELTA else lab.INDEX_DELTA)
            stored=lab.deflate(transformed,6)
            if len(stored)>=len(raw):
                stored,mode=raw,0
            rows.append(base.StoredPage(page.offset,cursor,page.size,len(stored),mode))
            payloads.append(stored)
            cursor+=len(stored)
    assert cursor<source.size
    header=base.HEADER.pack(new.MAGIC,source.size,len(rows),base.ENTRY.size,
                            bytes.fromhex(source.digest),0)
    (destination/source.payload_name).write_bytes(
        header+b"".join(r.encode() for r in rows)+b"".join(payloads))
    return new.verify(source,destination)


def write_fixture(root):
    root.mkdir(parents=True,exist_ok=True)
    road=compact_road(root/"road")
    # fake_source requires its parent to exist.
    r=forced_candidate(road,root/"road"/"candidate")
    terrain=terrain_fixture(root/"terrain"/"raw")
    base.build(terrain,root/"terrain"/"previous")
    pin=(terrain.digest,base.sha(terrain.verification))
    compact=open_terrain(root/"terrain"/"previous",pin,raw_payload=False)
    t=forced_candidate(compact,root/"terrain"/"candidate")
    for name,source,receipt in (("road",road,r),("terrain",compact,t)):
        data=dict(manifest=source.digest,logicalBytes=source.size,
                  storedBytes=receipt["storedBytes"],pages=len(source.pages))
        (root/name/"pins.json").write_text(json.dumps(data))
    print("PREDICTIVE_FIXTURES PASS")


class PredictiveStorageTests(unittest.TestCase):
    def test_full_adaptive_road_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=compact_road(root)
            before=(source.root/source.payload_name).read_bytes()
            report=new.build(source,root/"candidate")
            self.assertEqual(report["pages"],4)
            self.assertEqual(report["reverseReads"],4)
            self.assertEqual(report["logicalBytes"],source.size)
            self.assertTrue(report["originalPageHashesVerified"])
            self.assertLessEqual(report["storedBytes"],report["previousStoredBytes"])
            self.assertLessEqual(report["newZIPPayloadBytes"],report["previousZIPPayloadBytes"])
            self.assertFalse(report["nativeDecoderQualified"])
            self.assertFalse(report["actualIPA"])
            self.assertEqual(report["runtimeQualifiedCells"],[])
            self.assertEqual(before,(source.root/source.payload_name).read_bytes())
            self.assertEqual(new.verify(source,root/"candidate")["logicalSHA256"],report["logicalSHA256"])

    def test_v2_forced_modes_and_legacy_rejection(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=compact_road(root)
            result=forced_candidate(source,root/"forced")
            self.assertEqual(result["version"],2)
            path=root/"forced"/source.payload_name
            with self.assertRaises(ValueError):
                base.Reader(path,source)
            self.assertIn("3",result["modes"])
            # Force a V1 magic on a V2 container; old reader must reject modes.
            original=path.read_bytes()
            path.write_bytes(base.MAGIC+original[8:])
            with self.assertRaises(ValueError):
                new.Reader(path,source)
            path.write_bytes(original)

    def test_table_bounds_and_digest_corruption(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=compact_road(root)
            forced_candidate(source,root/"forced")
            path=root/"forced"/source.payload_name
            good=path.read_bytes()
            for pos in (0,8,16,20,24,56,64,72,80,84,92):
                data=bytearray(good);data[pos]^=1
                path.write_bytes(data)
                with self.assertRaises(ValueError):
                    new.Reader(path,source)
            for data in (good[:-1],good+b"x"):
                path.write_bytes(data)
                with self.assertRaises(ValueError):
                    new.Reader(path,source)
            path.write_bytes(good)
            reader=new.Reader(path,source)
            first=source.pages[0]
            row=reader.rows[first.offset]
            data=bytearray(good)
            data[row.stored_offset+row.stored_size//2]^=1
            path.write_bytes(data)
            with self.assertRaises(Exception):
                new.verify(source,root/"forced")

    def test_archive_regression_forces_exact_v1_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=compact_road(root)
            original=(source.root/source.payload_name).read_bytes()
            original_zip=base.zip_payload(source.root/source.payload_name)
            with patch.object(base,"zip_payload",side_effect=[original_zip,
                  original_zip+1,original_zip]):
                report=new.build(source,root/"candidate")
            self.assertTrue(report["fallbackToPrevious"])
            self.assertEqual(report["version"],1)
            self.assertEqual(report["archiveSavingsBytes"],0)
            self.assertEqual((root/"candidate"/source.payload_name).read_bytes(),original)

    def test_mixed_terrain_exact_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            raw=terrain_fixture(root/"raw")
            base.build(raw,root/"previous")
            source=open_terrain(root/"previous",(raw.digest,base.sha(raw.verification)),
                                raw_payload=False)
            result=forced_candidate(source,root/"forced")
            self.assertEqual(result["pages"],113)
            self.assertEqual(result["version"],2)
            self.assertIn("3",result["modes"])
            self.assertIn("4",result["modes"])

    def test_decode_and_immutable_metadata(self):
        raw=make_page()
        for mode,prediction in ((new.DELTA,lab.DELTA),(new.INDEX,lab.INDEX_DELTA)):
            encoded=lab.deflate(lab.predict(raw,prediction),6)
            self.assertEqual(new.decode(mode,encoded,len(raw)),raw)
            with self.assertRaises(ValueError):
                new.decode(mode,encoded+b"x",len(raw))
        with self.assertRaises(ValueError):
            new.decode(5,b"x",len(raw))
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=compact_road(root)
            new.build(source,root/"candidate")
            (root/"candidate"/"materials.json").write_text("changed")
            with self.assertRaises(ValueError):
                new.verify(source,root/"candidate")


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--swift-fixture",type=Path)
    args=p.parse_args()
    if args.swift_fixture:
        args.swift_fixture.mkdir(parents=True)
        (args.swift_fixture/"road").mkdir()
        # write_fixture creates root with exist_ok below; terrain fixture
        # creates its own parent directory.
        write_fixture(args.swift_fixture)
    else:
        unittest.main(argv=[__file__],verbosity=2)
