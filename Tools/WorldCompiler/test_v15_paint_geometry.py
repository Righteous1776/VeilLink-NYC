import unittest
import numpy as np
from v15_street_support import SurfaceIndex,TiledSurface
from v15_paint_geometry import select_mark,project,PALETTE,SURFACE_CLEARANCE

def floor(x0,z0,x1,z1,y,family="road-surface"):
    a=(x0,y(x0,z0),z0);b=(x1,y(x1,z0),z0)
    c=(x0,y(x0,z1),z1);d=(x1,y(x1,z1),z1)
    return SurfaceIndex([(a,d,b),(a,c,d)],[family]*2)

def mark(rgb=0xe6e2d6,y=.075):
    return select_mark(1,[(1,y,1),(15,y,2),(15,y,1)],rgb)

class PaintTest(unittest.TestCase):
    def test_signature(self):
        self.assertIsNotNone(mark())
        self.assertIsNone(mark(rgb=0xffffff))
        self.assertIsNone(mark(y=.22))

    def test_affine(self):
        a=floor(0,0,64,64,lambda x,z:0)
        b=floor(0,0,64,64,lambda x,z:10+x*.04+z*.01)
        rows,r=project(mark(),a,b,(0,0))
        self.assertAlmostEqual(r["sourceArea"],7)
        self.assertAlmostEqual(r["outputArea"],7,places=3)
        for tri in rows:
            for x,y,z in tri:
                self.assertAlmostEqual(y,10+x*.04+z*.01+SURFACE_CLEARANCE,places=5)

    def test_reject_walk(self):
        a=floor(0,0,64,64,lambda x,z:.05,"sidewalk")
        b=floor(0,0,64,64,lambda x,z:10)
        with self.assertRaisesRegex(ValueError,"source support family"):
            project(mark(),a,b,(0,0))

    def test_reject_gap(self):
        a=floor(0,0,64,64,lambda x,z:0)
        b=floor(0,0,8,64,lambda x,z:10)
        with self.assertRaises(ValueError):
            project(mark(),a,b,(0,0))

    def test_steep(self):
        a=floor(0,0,64,64,lambda x,z:0)
        b=floor(0,0,64,64,lambda x,z:10+x)
        with self.assertRaisesRegex(ValueError,"revised grade"):
            project(mark(),a,b,(0,0))

    def test_duplicate_surface(self):
        a=floor(0,0,64,64,lambda x,z:0)
        t=[[(0,10,0),(64,10,64),(64,10,0)],[(0,10,0),(0,10,64),(64,10,64)]]
        b=SurfaceIndex(t+t,["contact"]*4)
        rows,r=project(mark(),a,b,(0,0))
        self.assertAlmostEqual(r["sourceArea"],r["outputArea"],places=3)

if __name__=="__main__":
    unittest.main()
