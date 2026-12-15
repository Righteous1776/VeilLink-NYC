#!/usr/bin/env python3
"""Bit-exact regression and retained transport comparison fixtures."""
import json
import lzma
from pathlib import Path
import random
import struct
import tempfile
import unittest
import zlib

import v15_geometry_codec_lab as lab
import v15_regional_page_storage as base
from test_v15_regional_page_storage import make_page, fake_source, fixture_pages
from test_v15_regional_terrain_storage import terrain_mesh, fixture


class GeometryCodecTests(unittest.TestCase):
    def test_original_road_words_and_indices(self):
        for n,k in ((1,1),(1,3),(16,21),(257,511),(16000,48000)):
            for random_records in (False,True):
                raw=make_page(triangles=n,vertices=k,seed=n,random_records=random_records)
                for mode in lab.PREDICTORS:
                    encoded=lab.predict(raw,mode)
                    self.assertEqual(encoded[:32],raw[:32])
                    self.assertEqual(len(encoded),len(raw))
                    self.assertEqual(lab.restore(encoded,mode),raw)

    def test_original_terrain_words(self):
        for key in ((-24,-24),(0,0),(23,23)):
            for spacing in (1,8,64):
                raw=terrain_mesh(key,spacing,True)
                for mode in lab.PREDICTORS:
                    data=lab.predict(raw,mode)
                    self.assertEqual(data[:24],raw[:24])
                    self.assertEqual(lab.restore(data,mode),raw)

    def test_independent_word_prediction(self):
        raw=make_page(triangles=2,vertices=4)
        for mode in lab.PREDICTORS:
            encoded=lab.predict(raw,mode)
            header, sections=base.layout(raw)
            widths=(4,2,4,2)
            expected=bytearray(raw[:header])
            for section_id, ((start,end,count,stride),width) in enumerate(zip(sections,widths)):
                for field in range(0,stride,width):
                    source=[int.from_bytes(raw[start+i*stride+field:start+i*stride+field+width],
                                           "little") for i in range(count)]
                    previous=0
                    transformed=[]
                    for value in source:
                        if mode==lab.INDEX_DELTA and section_id!=1:
                            transformed.append(value)
                        elif mode==lab.XOR:
                            transformed.append(value^previous)
                        else:
                            transformed.append((value-previous)%(1<<(8*width)))
                        previous=value
                    for byte in range(width):
                        expected.extend((word>>(byte*8))&255 for word in transformed)
            self.assertEqual(encoded,expected)

    def test_wraparound_and_float_bit_identity(self):
        raw=bytearray(make_page(triangles=3,vertices=6))
        words=[0,0xffffffff,1,0x80000000,0x7fc00001,0x7f800000]
        for i,word in enumerate(words):
            struct.pack_into("<I",raw,32+i*20,word)
        for mode in lab.PREDICTORS:
            self.assertEqual(lab.restore(lab.predict(raw,mode),mode),raw)

    def test_frame_bounds(self):
        raw=make_page()
        for level in (6,9):
            compressed=lab.deflate(raw,level)
            self.assertEqual(lab.exact_deflate(compressed,len(raw)),raw)
            for data in (compressed[:-1],compressed+b"junk",b"",b"junk"):
                with self.assertRaises((ValueError,zlib.error)):
                    lab.exact_deflate(data,len(raw))
            for size in (len(raw)-1,len(raw)+1):
                with self.assertRaises(ValueError):
                    lab.exact_deflate(compressed,size)
        compressed=lzma.compress(raw,format=lzma.FORMAT_XZ,preset=6)
        self.assertEqual(lab.exact_lzma(compressed,len(raw)),raw)
        for data in (compressed[:-1],compressed+b"junk",b"",b"junk"):
            with self.assertRaises((ValueError,lzma.LZMAError)):
                lab.exact_lzma(data,len(raw))

    def test_candidate_fallback_and_no_loss(self):
        for raw in (make_page(),make_page(triangles=3,vertices=4,random_records=True)):
            mode,payload=base.choose(raw)
            results=lab.encode_candidates(raw,payload,mode)
            self.assertEqual(set(results),set(lab.METHODS))
            self.assertEqual(results["baseline"][0],payload)
            self.assertLessEqual(min(len(v[0]) for v in results.values()),len(payload))
            limited=lab.encode_candidates(raw,payload,mode,False)
            self.assertFalse(any(k.endswith("-lzma") for k in limited))
        with self.assertRaises(ValueError):
            lab.predict(make_page(),"unknown")

    def test_sampling_is_deterministic_and_bounded(self):
        class Page:
            def __init__(self,size):self.size=size
        pages=[Page((i*17)%101+1) for i in range(1000)]
        for count in (1,2,64,512):
            keys=lab.sample_indices(pages,count)
            self.assertEqual(len(set(keys)),count)
            self.assertEqual(keys,lab.sample_indices(pages,count))
            self.assertEqual(keys,sorted(keys))
        self.assertEqual(lab.sample_indices(pages[:3],64),[0,1,2])
        for n in (0,513):
            with self.assertRaises(ValueError):
                lab.sample_indices(pages,n)

    def test_compact_source_measurement(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            original=fake_source(root/"raw",fixture_pages())
            base.build(original,root/"compact")
            pin=(original.digest,base.sha(original.verification),len(original.pages),original.size)
            compact=base.open_source(root/"compact","se",pin,raw_payload=False)
            before=(root/"compact"/"pages.bin").read_bytes()
            report=lab.measure(compact,2,include_lzma=False)
            self.assertEqual(report["sampledPages"],2)
            self.assertEqual(report["scope"],"size-stratified-sample")
            self.assertFalse(report["completeArchiveMeasured"])
            self.assertFalse(report["nativeDecoderQualified"])
            self.assertFalse(report["actualIPA"])
            self.assertFalse(report["releaseAccepted"])
            self.assertEqual(report["runtimeQualifiedCells"],[])
            self.assertGreaterEqual(report["bestDeflateSavingsBytes"],0)
            self.assertEqual((root/"compact"/"pages.bin").read_bytes(),before)
            full=lab.measure(compact,1,all_pages=True,include_lzma=False)
            self.assertEqual(full["sampledPages"],4)
            self.assertEqual(full["sampledLogicalBytes"],original.size)
            self.assertEqual(full["scope"],"all-pages")
            self.assertFalse(full["completeArchiveMeasured"])
            self.assertEqual(sum(full["deflateChoices"].values()),4)
            self.assertEqual(full["baselineStoredBytes"],len(before)-64-4*32)


if __name__=="__main__":
    unittest.main(verbosity=2)
