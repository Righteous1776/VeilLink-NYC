import math
import struct
import unittest
from collections import OrderedDict

import numpy as np
from shapely.geometry import box

from v15_authority_terrain_field import TerrainField,TriangleTile
from v15_urban_sources import Mass,Spatial,LotDomains,sha
from v15_urban_grade import classify
from v15_urban_mesh import CellMesh,quantize
from build_v15_regional_foundations import (
    DOMAIN,FROZEN,STEP,emitted_group,prepare_groups,translate_record,group_keys,
)
from reconcile_v15_foundation_authority import encode,decode


def fixture_tile(key,missing=False):
    x,z=key
    v=np.array([[0,10+x*.1+z*.1,0],[64,10+(x+1)*.1+z*.1,0],
        [0,10+x*.1+(z+1)*.1,64],[64,10+(x+1)*.1+(z+1)*.1,64]],dtype="<f4")
    t=np.array([[0,3,1],[0,2,3]],dtype="<u4")
    if missing:t=t[:1]
    return TriangleTile(key,v,t,expected_area=2048 if missing else 4096)


class TestField(TerrainField):
    def __init__(self,keys,missing=()):
        self.extent=set(keys)
        self.domain=DOMAIN
        self.tiles={k:fixture_tile(k,k in missing) for k in keys}

    def tile(self,key):
        return self.tiles[key]


def mass(i,x,z,y=5,w=4,h=10,d=4,r=0):
    raw=struct.pack("<II8fIf",i,0,x,y,z,w,h,d,r,.5,0,0)
    return Mass.decode(raw),raw


class RegionalFoundationTests(unittest.TestCase):
    def setUp(self):
        self.field=TestField({(10,0),(11,0),(10,-1),(11,-1)})
        provenance={k:"a"*64 for k in ("city-config.js","city-grid.js","nyc-geodata.js","buildings.js")}
        self.lots=LotDomains(dict(schema="nyc-v15-buildable-domains.v1",status="game-authoring-domains",
            sourceProvenance=provenance,blocks=[dict(id=1,park=0,median=False,
            curb=[[640,-64],[768,-64],[768,64],[640,64]],
            lots=[[[641,-63],[767,-63],[767,63],[641,63]]])]),provenance)
        self.empty=Spatial([])

    def classify(self,masses,field=None,roads=None):
        return classify(masses,self.lots,roads or self.empty,self.empty,self.empty,self.empty,
            field or self.field,domain=DOMAIN,excluded=FROZEN)

    def test_real_affine_group(self):
        a,_=mass(1,680,12)
        groups,rows=self.classify({1:a})
        self.assertEqual(len(groups),1)
        self.assertEqual(rows[0]["status"],"level-group-candidate")
        self.assertGreater(groups[0].offset,10)
        admitted,cells,members,records=prepare_groups(groups,rows,self.field)
        self.assertEqual(set(admitted),{1})
        self.assertEqual(set(cells),{(10,0)})
        visual,ground,air,counts=decode(encode(cells[(10,0)]),(10,0))
        self.assertGreater(len(visual),0)
        self.assertEqual(set(air),{1})
        self.assertEqual(set(ground),{1})
        self.assertEqual(records[1]["status"],"candidate-foundation")

    def test_shared_boundary_group(self):
        a,_=mass(1,704,12,w=6)
        b,_=mass(2,704,12,y=15,w=3,d=3)
        groups,rows=self.classify({1:a,2:b})
        self.assertEqual(len(groups),1)
        self.assertEqual(group_keys(groups[0],self.field),{(10,0),(11,0)})
        cells=emitted_group(groups[0],self.field)
        self.assertEqual(set(cells),{(10,0),(11,0)})
        for key,c in cells.items():
            _,g,air,_=decode(encode(c),key)
            self.assertEqual(set(air),{1,2})
            self.assertEqual(set(g),{1})

    def test_missing_quad_rejects(self):
        a,_=mass(1,650,55)
        field=TestField({(10,0)},missing={(10,0)})
        groups,rows=self.classify({1:a},field)
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"survey-footprint-review")

    def test_roads_protected(self):
        a,_=mass(1,680,12)
        groups,rows=self.classify({1:a},roads=Spatial([(0,box(679,11,682,13))]))
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"known-width-road-overlap-review")

    def test_original_translation(self):
        a,raw=mass(1,680,12)
        moved=translate_record(raw,a,10.125)
        self.assertEqual(moved[:12],raw[:12])
        self.assertEqual(moved[16:],raw[16:])
        self.assertAlmostEqual(Mass.decode(moved).y,a.y+10.125)
        with self.assertRaises(ValueError):
            translate_record(raw,a,math.nan)

    def test_frozen_boundary_excluded(self):
        a,_=mass(1,380,0,w=10)
        groups,rows=self.classify({1:a})
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"inherited-world-boundary-review")

    def test_regional_lattice(self):
        for x in (-1536,640,1472):
            for i in range(1000):
                p=quantize((x+i*.00071,10,i*.00041),(x,0),STEP)
                self.assertEqual(p[0]*STEP,round(p[0]*STEP))
                self.assertEqual(p[2]*STEP,round(p[2]*STEP))
                self.assertEqual(np.float32(p[0]+x),p[0]+x)

    def test_hold_atomic_on_missing_neighbor(self):
        a,_=mass(1,704,12,w=6)
        groups,rows=self.classify({1:a})
        field=TestField({(10,0)})
        accepted,cells,_,records=prepare_groups(groups,rows,field)
        self.assertFalse(accepted)
        self.assertFalse(cells)
        self.assertEqual(records[1]["status"],"review")


if __name__=="__main__":
    unittest.main()
