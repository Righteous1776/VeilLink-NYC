import unittest
from types import SimpleNamespace
import numpy as np
from shapely.geometry import box
from v15_urban_grade import GradedGroup
from v15_urban_mesh import CellMesh
from reconcile_v15_foundation_authority import (
    reconcile_group, emit_level, encode, decode, compare_obstacles,
)
from test_v15_authority_terrain_field import FieldFixture, plane_tile

class FoundationTests(unittest.TestCase):
    def setUp(self):
        self.f=FieldFixture({(0,0):plane_tile((0,0),.01),
                             (1,0):plane_tile((1,0),.01)})
        p=box(60,12,68,16)
        self.g=GradedGroup(7,2,[],[],p,p,3.34,3.34,3.2,3.5,.16,.14)
    def test_fixed_level(self):
        g,r=reconcile_group(self.f,self.g,None)
        self.assertIsNotNone(g)
        self.assertEqual(g.level,self.g.level)
        self.assertEqual(g.offset,self.g.offset)
        self.assertAlmostEqual(g.low,3.2)
        self.assertAlmostEqual(g.high,3.48)
        self.assertEqual(r["status"],"admitted-fixed-level")
        self.assertAlmostEqual(r["cutVolume"],r["fillVolume"],delta=1e-5)
    def test_held_policy(self):
        self.g.level=1.
        g,r=reconcile_group(self.f,self.g,None)
        self.assertIsNone(g)
        self.assertIn("cut-limit",r["reasons"])
    def test_stepped_sections(self):
        sections=[SimpleNamespace(level=3.2,footprint=box(60,12,64,16)),
                  SimpleNamespace(level=3.5,footprint=box(64,12,68,16))]
        g,r=reconcile_group(self.f,self.g,SimpleNamespace(sections=sections))
        self.assertIsNotNone(g)
        self.assertEqual(len(r["gradeSections"]),2)
        self.assertEqual(r["gradeSections"][0]["levelY"],3.2)
    def test_cross_cell_skirt_and_payload(self):
        for key in ((0,0),(1,0)):
            c=CellMesh(*key)
            emit_level(c,self.g,self.f)
            self.assertGreater(c.counters["skirt"],0)
            self.assertGreater(c.counters["pad"],0)
            raw=encode(c)
            v,b,a,m=decode(raw,key)
            self.assertEqual(len(v),c.triangles)
            self.assertEqual(m["padTriangles"],c.triangles)
            self.assertEqual(b,{})
            self.assertEqual(a,{})
            self.assertTrue(np.isfinite(v).all())
            with self.assertRaises(ValueError):decode(raw[:-1],key)
    def test_empty_building_cell(self):
        raw=encode(CellMesh(0,0))
        v,_,_,m=decode(raw,(0,0))
        self.assertEqual(len(v),0)
        self.assertEqual(m["buildingTriangles"],0)
    def test_original_obstacle_transform(self):
        b={7:(3.,4.,2.,2.,0.)}
        a={7:(3.,4.,2.,2.,0.,1.,10.)}
        self.assertEqual(compare_obstacles(b,a,b,a),(0,0.))
        new={7:(3.,4.,2.,2.,0.,.99,10.)}
        self.assertEqual(compare_obstacles(b,a,b,new)[0],1)
        with self.assertRaises(ValueError):
            compare_obstacles(b,a,b,{7:(3.,4.,2.,2.,0.,.5,10.)})
        with self.assertRaises(ValueError):
            compare_obstacles(b,a,b,{7:(3.,4.,2.,2.,0.,1.,11.)})
        with self.assertRaises(ValueError):compare_obstacles(b,a,{},a)

if __name__=="__main__":unittest.main()
