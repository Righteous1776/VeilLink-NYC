import unittest
import numpy as np
from shapely.geometry import box, Polygon
from v15_street_support import Plane, SurfaceIndex, TiledSurface, match_support

def floor(x0,z0,x1,z1,fn):
    a=[x0,fn(x0,z0),z0]
    b=[x1,fn(x1,z0),z0]
    c=[x0,fn(x0,z1),z1]
    d=[x1,fn(x1,z1),z1]
    return [[a,d,b],[a,c,d]]

def surface(tris,family):
    return SurfaceIndex(tris,[family]*len(tris))

class SupportTest(unittest.TestCase):
    def test_exact_top(self):
        lower=floor(0,0,4,4,lambda x,z:0)
        upper=floor(0,0,4,4,lambda x,z:.22)
        s=SurfaceIndex(lower+upper,["road"]*2+["walk"]*2)
        e=s.envelope(box(1,1,3,3))
        self.assertEqual(e.families,{"walk"})
        self.assertAlmostEqual(e.area,4)
        self.assertEqual(e.range(),(.22,.22))

    def test_crossing_planes(self):
        a=floor(0,0,4,4,lambda x,z:x)
        b=floor(0,0,4,4,lambda x,z:4-x)
        s=SurfaceIndex(a+b,["a"]*2+["b"]*2)
        e=s.envelope(box(0,0,4,4))
        self.assertEqual(e.families,{"a","b"})
        self.assertAlmostEqual(e.at(2,2),2)
        self.assertAlmostEqual(e.at(3,1),3)
        self.assertAlmostEqual(e.range()[1],4)

    def test_gap_rejected(self):
        s=surface(floor(0,0,1,1,lambda x,z:0),"road")
        with self.assertRaisesRegex(ValueError,"support gap"):
            s.envelope(box(0,0,2,2))

    def test_same_height_ambiguity(self):
        a=floor(0,0,3,3,lambda x,z:.1)
        s=SurfaceIndex(a+a,["road"]*2+["walk"]*2)
        with self.assertRaisesRegex(ValueError,"source|original"):
            match_support(s,s,box(1,1,2,2),(1.5,1.5),{"road"},True)

    def test_plate_fitted(self):
        a=surface(floor(0,0,4,4,lambda x,z:0),"road")
        b=surface(floor(0,0,4,4,lambda x,z:10+x*.05+z*.02),"current")
        r=match_support(a,b,box(1,1,2,2),(1.5,1.5),{"road"},True)
        self.assertAlmostEqual(r["offset"],10.105)
        self.assertAlmostEqual(r["plane"].dx,.05)
        self.assertLess(r["error"],1e-10)

    def test_nonplanar_plate(self):
        a=surface(floor(0,0,4,4,lambda x,z:0),"road")
        b=surface(floor(0,0,2,4,lambda x,z:x*.1)+floor(2,0,4,4,lambda x,z:(4-x)*.1),"current")
        with self.assertRaisesRegex(ValueError,"revised plate relief"):
            match_support(a,b,box(1,1,3,3),(2,2),{"road"},True)

    def test_upright_shift(self):
        a=surface(floor(0,0,4,4,lambda x,z:.22),"walk")
        b=surface(floor(0,0,4,4,lambda x,z:12+.01*x),"current")
        r=match_support(a,b,box(1,1,2,2),(1.5,1.5),{"walk"},False)
        self.assertAlmostEqual(r["offset"],11.80)
        self.assertIsNone(r["plane"])

    def test_upright_reject_step(self):
        a=surface(floor(0,0,4,4,lambda x,z:.22),"walk")
        b=surface(floor(0,0,2,4,lambda x,z:12)+floor(2,0,4,4,lambda x,z:12.4),"current")
        with self.assertRaisesRegex(ValueError,"upright support relief"):
            match_support(a,b,box(1,1,3,3),(2,2),{"walk"},False)

    def test_cross_tile(self):
        a=surface(floor(0,0,64,64,lambda x,z:x*.01),"road")
        b=surface(floor(64,0,128,64,lambda x,z:x*.01),"road")
        t=TiledSurface({(0,0):a,(1,0):b})
        e=t.envelope(box(63.5,10,64.5,11))
        self.assertAlmostEqual(e.area,1)
        self.assertAlmostEqual(e.at(64,10.5),.64)
        self.assertAlmostEqual(e.range()[0],.635)
        self.assertAlmostEqual(e.range()[1],.645)

    def test_missing_tile(self):
        a=surface(floor(0,0,64,64,lambda x,z:0),"road")
        with self.assertRaisesRegex(ValueError,"tile missing"):
            TiledSurface({(0,0):a}).envelope(box(63,1,65,2))

    def test_plane_intersection_error(self):
        a=surface(floor(0,0,4,4,lambda x,z:x*.01+z*.02+3),"road")
        e=a.envelope(box(1,1,3,3))
        self.assertAlmostEqual(e.deviation(Plane(.01,.02,3)),0)

if __name__=="__main__":
    unittest.main()
