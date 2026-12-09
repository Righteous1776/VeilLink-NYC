import unittest
from collections import OrderedDict
import numpy as np
from shapely.geometry import Polygon, box
from v15_authority_terrain_field import TerrainField, TriangleTile, cell_candidates

class FieldFixture(TerrainField):
    def __init__(self, tiles):
        self.cache=OrderedDict(tiles)
        self.extent=set(tiles)
        self.domain=box(0,0,128,64)
        self.rows={}
    def tile(self,key):
        return self.cache[key]

def plane_tile(key, slope=.1, mismatch=0):
    x=key[0]*64
    v=np.array([[0,0,0],[0,0,64],[64,0,64],[64,0,0],[32,0,32]],dtype=np.float64)
    v[:,1]=2+slope*(v[:,0]+x)+.05*v[:,2]+mismatch
    t=np.array([[4,0,1],[4,1,2],[4,2,3],[4,3,0]])
    return TriangleTile(key,v,t)

class TerrainFieldTests(unittest.TestCase):
    def setUp(self):
        self.f=FieldFixture({(0,0):plane_tile((0,0)),(1,0):plane_tile((1,0))})
    def test_cross_cell_sample(self):
        for x,z in ((0,0),(64,20),(128,64),(64,0),(32,32),(127.9,10)):
            self.assertAlmostEqual(self.f.sample(x,z),2+.1*x+.05*z)
    def test_exact_footprint_integration(self):
        p=box(60,12,68,16)
        lo,hi,mean=self.f.footprint_stats(p)
        self.assertAlmostEqual(lo,8.6)
        self.assertAlmostEqual(hi,9.6)
        self.assertAlmostEqual(mean,9.1)
        s=self.f.section(p,0)
        r=s.volumes(9.1)
        self.assertAlmostEqual(r.cut,r.fill,delta=3e-5)
        self.assertGreater(r.cut,0)
    def test_hole_preserved(self):
        p=Polygon([(40,10),(80,10),(80,30),(40,30)],
                  holes=[[(50,15),(70,15),(70,25),(50,25)]])
        s=self.f.section(p,0)
        self.assertAlmostEqual(sum(q.shape.area for q in s.pieces),p.area)
        self.assertAlmostEqual(s.integral/p.area,9.)
    def test_exact_cross_cell_edge(self):
        a,b=(10,3),(110,51)
        chain=self.f.edge(a,b)
        self.assertGreater(len(chain),3)
        self.assertTrue(any(abs(x-64)<1e-7 for x,_,_ in chain))
        for x,y,z in chain:self.assertAlmostEqual(y,2+.1*x+.05*z)
        reverse=self.f.edge(b,a)
        np.testing.assert_allclose(chain,reverse[::-1],atol=1e-7)
    def test_seam_edge(self):
        chain=self.f.edge((64,0),(64,64))
        self.assertEqual(len(chain),2)
        self.assertAlmostEqual(chain[1][1],11.6)
    def test_missing_cell(self):
        f=FieldFixture({(0,0):plane_tile((0,0))})
        with self.assertRaises(ValueError):f.edge((60,20),(68,20))
        with self.assertRaises(ValueError):f.section(box(60,20,68,22),0)
    def test_wrong_height_at_seam(self):
        f=FieldFixture({(0,0):plane_tile((0,0)),(1,0):plane_tile((1,0),mismatch=.01)})
        with self.assertRaises(ValueError):f.sample(64,20)
        with self.assertRaises(ValueError):f.edge((60,20),(68,20))
    def test_exact_outer_ownership(self):
        self.assertEqual(set(cell_candidates((64,20,64,20),self.f.extent)),{(0,0),(1,0)})
    def test_invalid_query(self):
        with self.assertRaises(ValueError):self.f.sample(float("nan"),1)
        with self.assertRaises(ValueError):self.f.edge((-1,3),(10,3))
        with self.assertRaises(ValueError):self.f.section(box(-1,3,10,5),0)

if __name__=="__main__":unittest.main()
