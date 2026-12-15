#!/usr/bin/env python3
"""Byte-level staging tests. Real retained manifests are verified in CI."""
from __future__ import annotations
import json
from pathlib import Path
import tempfile
import unittest

import stage_v15_regional_candidate as stage
import v15_regional_page_storage as codec
from test_v15_regional_page_storage import fake_source, fixture_pages
from test_v15_regional_terrain_storage import fixture as terrain_fixture
from v15_regional_terrain_storage import open_terrain


class CandidateTests(unittest.TestCase):
    def test_copy_requires_exact_hash_and_extent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            src=root/"source.bin"
            raw=bytes(range(256))*4097
            src.write_bytes(raw)
            dest=root/"candidate"/"data.bin"
            self.assertEqual(stage.copy_file(src,dest,len(raw),codec.sha(raw)),len(raw))
            self.assertEqual(dest.read_bytes(),raw)
            with self.assertRaises(ValueError):
                stage.copy_file(src,dest)
            with self.assertRaises(ValueError):
                stage.copy_file(src,root/"wrong.bin",len(raw)-1)
            with self.assertRaises(ValueError):
                stage.copy_file(src,root/"wrong.bin",expected_sha="0"*64)
            self.assertFalse((root/"wrong.bin").exists())
            alias=root/"alias"
            alias.symlink_to(src)
            with self.assertRaises(ValueError):
                stage.copy_file(alias,root/"aliased.bin")

    def test_compact_only_road_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=fake_source(root/"raw",fixture_pages())
            packed=root/"packed"
            original=codec.build(source,packed)
            pin=(source.digest,codec.sha(source.verification),len(source.pages),source.size)
            with self.assertRaises(ValueError):
                codec.open_source(packed,"se",pin)
            compact=codec.open_source(packed,"se",pin,raw_payload=False)
            target=root/"candidate"
            result=stage.copy_transport(compact,packed,target)
            self.assertEqual(result["logicalSHA256"],original["logicalSHA256"])
            self.assertEqual(result["storedBytes"],original["storedBytes"])
            self.assertEqual(result["pages"],4)
            self.assertEqual(set(p.name for p in target.iterdir()),
                             {"regional-face-pages.json","verification.json","materials.json","pages.bin"})
            self.assertFalse((target/"storage-receipt.json").exists())
            path=target/"pages.bin"
            # DEFLATE padding can change without changing decoded bytes.
            # Corrupt the authenticated page table instead, then independently
            # corrupt a known raw-mode payload where every bit is meaningful.
            good=path.read_bytes()
            data=bytearray(good)
            data[24]^=1
            path.write_bytes(data)
            with self.assertRaises(ValueError):
                stage.compact_replay(compact,target)
            path.write_bytes(good)
            reader=codec.Reader(path,compact)
            raw_row=next(row for row in reader.rows.values() if row.mode==codec.RAW)
            data=bytearray(good)
            data[raw_row.stored_offset]^=1
            path.write_bytes(data)
            with self.assertRaises(ValueError):
                stage.compact_replay(compact,target)

    def test_compact_only_terrain_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            raw=terrain_fixture(root/"raw")
            packed=root/"packed"
            result=codec.build(raw,packed)
            pin=(raw.digest,codec.sha(raw.verification))
            with self.assertRaises(ValueError):
                open_terrain(packed,pin)
            compact=open_terrain(packed,pin,raw_payload=False)
            replay=stage.copy_transport(compact,packed,root/"candidate")
            self.assertEqual(replay["pages"],113)
            self.assertEqual(replay["logicalSHA256"],result["logicalSHA256"])
            self.assertEqual(set(p.name for p in (root/"candidate").iterdir()),
                             {"regional-mesh.json","verification.json","mesh.bin"})

    def test_inventory_replay_detects_mutations(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)/"candidate"
            root.mkdir()
            (root/"a").write_bytes(b"one")
            (root/"folder").mkdir()
            (root/"folder"/"b").write_bytes(b"two")
            members=stage.inventory(root)
            receipt=dict(schema=stage.SCHEMA,status="visual-candidate-not-active",
                         runtimeQualifiedCells=[],actualIPA=False,members=members,
                         memberCount=2,candidateBytes=6,
                         inventorySHA256=codec.sha(stage.canonical(members)))
            self.assertTrue(stage.verify_inventory(root,receipt))
            (root/"a").write_bytes(b"ONE")
            with self.assertRaises(ValueError):
                stage.verify_inventory(root,receipt)
            (root/"a").write_bytes(b"one")
            (root/"folder"/"extra").write_bytes(b"x")
            with self.assertRaises(ValueError):
                stage.verify_inventory(root,receipt)
            (root/"folder"/"extra").unlink()
            (root/"folder"/"link").symlink_to(root/"a")
            with self.assertRaises(ValueError):
                stage.verify_inventory(root,receipt)

    def test_primary_scope_and_invalid_ids(self):
        self.assertEqual(len(stage.PRIMARY),110)
        self.assertEqual(len(stage.DOMAIN),2304)
        self.assertTrue(stage.PRIMARY.issubset(stage.DOMAIN))
        for valid in ([],[0],[0,1,3],[999999]):
            self.assertTrue(stage.sorted_ids(valid))
        for bad in ([1,0],[0,0],[-1],[1000000],[True],None):
            self.assertFalse(stage.sorted_ids(bad))

if __name__=="__main__":
    unittest.main(verbosity=2)
