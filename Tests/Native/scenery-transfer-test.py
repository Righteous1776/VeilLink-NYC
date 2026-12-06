import importlib.util
import json
import math
from pathlib import Path
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location("scenery_transfer",ROOT/"Tools/WorldCompiler/scenery-transfer.py")
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

class FakePage:
    def __init__(self, data):
        self.data=data
        self.max_chunk=0
        self.calls=0
        self.short=False
    def evaluate(self, code, args=None):
        if args is not None:
            k,a,b=args
            self.calls+=1
            self.max_chunk=max(self.max_chunk,b-a)
            result=self.data[k][a:b]
            return result[:-1] if self.short else result
        if "delete globalThis" in code:
            return None
        fields=m.FIELDS + (("triangleScopes",) if "nycCaptureTerrain" in code else ())
        return {"meta":{k:v for k,v in self.data.items() if k not in fields},
                "lengths":{k:len(self.data[k]) for k in fields}}

def fixture(n=10001):
    return {"stats":{"groundTriangles":n},"materials":[{"legacyRGB":1}],
            "triangles":[-0.125,0.0,2.5,1,0,3,2,3,4,1,2]*n,
            "triangleMaterialIDs":[0]*n,
            "vertexAttributes":[0,1,0,0.125,-0.25,3]*3*n}

class TransferTest(unittest.TestCase):
    def test_roundtrip(self):
        with tempfile.TemporaryDirectory() as d:
            target=Path(d)/"scenery.json"
            data=fixture()
            page=FakePage(data)
            self.assertEqual(m.transfer(page,target,progress=lambda _:None),{"stats":data["stats"],"materials":data["materials"]})
            self.assertEqual(json.loads(target.read_text()),data)
            self.assertGreater(page.calls,3)
            self.assertLessEqual(page.max_chunk,m.STEP)
            self.assertFalse(target.with_suffix(".json.tmp").exists())

    def test_terrain_scope_roundtrip_and_length_gate(self):
        with tempfile.TemporaryDirectory() as d:
            target=Path(d)/"terrain.json"
            data=fixture(10001)
            data["triangleScopes"]=["ground","liberty"]*5000+["ground"]
            page=FakePage(data)
            m.transfer(page,target,kind="terrain",progress=lambda _:None)
            self.assertEqual(json.loads(target.read_text()),data)
            self.assertLessEqual(page.max_chunk,m.STEP)
            original=target.read_bytes()
            data["triangleScopes"].pop()
            with self.assertRaises(ValueError):
                m.transfer(FakePage(data),target,kind="terrain",progress=lambda _:None)
            self.assertEqual(target.read_bytes(),original)
            self.assertFalse(target.with_suffix(".json.tmp").exists())

    def test_budget_diagnostic_without_allocating_geometry(self):
        class OversizePage(FakePage):
            def evaluate(self, code, args=None):
                if args is not None:
                    raise AssertionError("must reject before any array transfer")
                n=m.SCENERY_MAX_TRIANGLES+1
                return {"meta":{"stats":{"groundTriangles":n}},
                        "lengths":{"triangles":n*11,"triangleMaterialIDs":n,
                                   "vertexAttributes":n*18}}
        with tempfile.TemporaryDirectory() as d:
            target=Path(d)/"scenery.json"
            target.write_text("previous")
            logs=[]
            with self.assertRaisesRegex(ValueError,"budget exceeded: 1500001 > 1500000"):
                m.transfer(OversizePage({}),target,progress=logs.append)
            self.assertIn('"triangles":16500011',logs[0])
            self.assertEqual(target.read_text(),"previous")

    def test_measured_scenery_count_enters_transfer_terrain_rejects(self):
        class FirstChunk(Exception):
            pass
        class MeasuredPage(FakePage):
            def evaluate(self, code, args=None):
                if args is not None:
                    self.calls+=1
                    raise FirstChunk()
                n=1362491
                lengths={"triangles":n*11,"triangleMaterialIDs":n,
                         "vertexAttributes":n*18}
                if "nycCaptureTerrain" in code:
                    lengths["triangleScopes"]=n
                return {"meta":{"stats":{"groundTriangles":844875,
                         "landmarkTriangles":517616}},"lengths":lengths}
        with tempfile.TemporaryDirectory() as d:
            target=Path(d)/"scenery.json"
            target.write_text("previous")
            page=MeasuredPage({})
            with self.assertRaises(FirstChunk):
                m.transfer(page,target,progress=lambda _:None)
            self.assertEqual(page.calls,1)
            with self.assertRaisesRegex(ValueError,"1362491 > 1000000"):
                m.transfer(MeasuredPage({}),target,kind="terrain",progress=lambda _:None)
            self.assertEqual(target.read_text(),"previous")
            self.assertFalse(target.with_suffix(".json.tmp").exists())

    def test_invalid_preserves_previous(self):
        for case in ("length","nan","short","pageerror"):
            with self.subTest(case=case),tempfile.TemporaryDirectory() as d:
                target=Path(d)/"scenery.json"
                target.write_text("previous")
                data=fixture(2)
                page=FakePage(data)
                if case=="length": data["vertexAttributes"].pop()
                if case=="nan": data["triangles"][0]=math.nan
                if case=="short": page.short=True
                def check():
                    if case=="pageerror" and page.calls: raise RuntimeError("browser")
                with self.assertRaises((ValueError,RuntimeError)):
                    m.transfer(page,target,progress=lambda _:None,check_errors=check)
                self.assertEqual(target.read_text(),"previous")
                self.assertFalse(target.with_suffix(".json.tmp").exists())

if __name__=="__main__":
    unittest.main()
