import unittest
import numpy as np
from build_v15_primary_terrain_extension import choose_extent,triangulate,split_edge,source_height
from recover_v15_source_bounded_terrain import seam_signature,check_seams
from build_v15_primary_ownership import EXTENT

class ExtensionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.nodes={(x,z):2000+x+2*z for x in range(-1,130) for z in range(-1,66)}

    def test_bounds(self):
        cells,bounds,held=choose_extent([dict(id=1,bounds=[300,1,386,20]),
                                        dict(id=2,bounds=[500,1,520,20])])
        self.assertEqual(bounds,[-4,-4,6,4])
        self.assertEqual(len(cells),99)
        self.assertTrue(EXTENT<=cells)
        self.assertEqual(held,[2])

    def test_triangle_split(self):
        a=(0,0);b=(1,1);c=(1,0)
        t=split_edge([(a,b,c)],(.5,0))
        self.assertEqual(len(t),2)
        self.assertTrue(all((.5,0) in p for p in t))
        with self.assertRaises(ValueError):split_edge([(a,b,c)],(.5,.1))

    def test_plain_seam(self):
        a,b,_=triangulate((0,0),self.nodes,{})
        c,d,_=triangulate((1,0),self.nodes,{})
        self.assertEqual(check_seams({(0,0):seam_signature(a,b),(1,0):seam_signature(c,d)}),1)
        self.assertEqual(len(b),8192)

    def test_inherited_subdivision(self):
        y=source_height(self.nodes,64,12.5)+.05
        a,b,_=triangulate((0,0),self.nodes,{(64,12.5):y})
        c,d,_=triangulate((1,0),self.nodes,{(0,12.5):y})
        self.assertEqual(check_seams({(0,0):seam_signature(a,b),(1,0):seam_signature(c,d)}),1)
        self.assertEqual(len(b),8193)

    def test_invalid_displacement(self):
        with self.assertRaises(ValueError):triangulate((0,0),self.nodes,{(64,12.5):100})

if __name__=="__main__":unittest.main()
