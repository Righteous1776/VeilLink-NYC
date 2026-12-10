import json
from pathlib import Path
import struct
import tempfile
import unittest
from types import SimpleNamespace

from build_v15_primary_ownership import (
    runs,expand_runs,classify_static,verify_projected_source,foundation_ranges,
)
from v15_urban_mesh import CellMesh,PAD_RGB
from reconcile_v15_foundation_authority import encode
from v15_urban_sources import Mass,sha

class PrimaryOwnershipTests(unittest.TestCase):
    def test_ranges(self):
        values=[0,1,2,5,7,8]
        self.assertEqual(runs(values),[[0,3],[5,1],[7,2]])
        self.assertEqual(expand_runs(runs(values),9),values)
        self.assertEqual(runs([]),[])
        for bad in ([2,1],[0,0],[-1]):
            with self.assertRaises(ValueError):runs(bad)
        for bad in ([[1,0]],[[1,2],[2,1]],[[0,10]]):
            with self.assertRaises(ValueError):expand_runs(bad,9)

    def test_classification_preserves_raised_vertical_and_protected(self):
        def tri(y,z=1):
            return struct.pack("<12f",0,y,0,42,1,y,0,42,0,y,z,42)
        geometry=b"".join((tri(0),tri(.6),tri(0,0),tri(0),tri(0)))
        mats=struct.pack("<5H",0,0,0,1,0)
        table=[dict(legacyRGB=42,family="road-surface"),dict(legacyRGB=42,family="standard")]
        row=dict(offset=0,count=5,scopeRuns=[["ground",4],["landmark",1]])
        selected,retained,reasons=classify_static(row,geometry,mats,table)
        self.assertEqual(selected,[0])
        self.assertEqual(retained,[1,2,3,4])
        self.assertEqual(sum(reasons.values()),4)
        row["scopeRuns"]=[["ground",6]]
        with self.assertRaises(ValueError):classify_static(row,geometry,mats,table)

    def test_projection_receipt(self):
        with tempfile.TemporaryDirectory() as temp:
            p=Path(temp)
            rows=[dict(source=12,first=0,count=2,sourceArea=1.,outputArea=1.),
                  dict(source=14,first=2,count=3,sourceArea=2.,outputArea=2.)]
            raw=json.dumps(rows).encode()
            (p/"0_0.json").write_bytes(raw)
            r=dict(x=0,z=0,ledgerSHA256=sha(raw),status="classified-candidate",sourceTriangles=2,triangles=5)
            verify_projected_source(p,r,dict(offset=12*48),[0,2])
            with self.assertRaises(ValueError):verify_projected_source(p,r,dict(offset=12*48),[0,1])

    def test_foundation_exact_replay(self):
        m=Mass(3,0,8,4,8,3,8,3,0,.5,0,0,"unused")
        g=SimpleNamespace(id=3,members=[m],ground_ids=[3],offset=2.,low=1.)
        c=CellMesh(0,0)
        c.add([(6,2,6),(6,2,7),(7,2,6)],PAD_RGB,"pad")
        c.building(m,g)
        c.add([(8,2,8),(8,2,9),(9,2,8)],PAD_RGB,"pad")
        raw=encode(c)
        result=foundation_ranges(raw,(0,0),dict(groupIDs=[3]),{3:g},{3:m})
        self.assertEqual(result["padTriangles"],2)
        self.assertEqual(result["buildingTriangles"],10)
        self.assertEqual(result["padRuns"],[[0,1],[11,1]])
        g.offset=3.
        with self.assertRaises(ValueError):foundation_ranges(raw,(0,0),dict(groupIDs=[3]),{3:g},{3:m})

if __name__=="__main__":unittest.main()
