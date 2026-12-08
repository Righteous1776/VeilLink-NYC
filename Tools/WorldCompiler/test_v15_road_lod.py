import unittest
from build_v15_road_lod import edge_compare
class EdgeTest(unittest.TestCase):
    def test_split(self):
        a={(1,0):[(0,10,1.,2.)]}
        b={(1,0):[(0,5,1.,1.5),(5,10,1.5,2.)]}
        self.assertEqual(edge_compare(a,b),0)
    def test_gap(self):
        self.assertIsNone(edge_compare({(1,0):[(0,10,0,0)]},{(1,0):[(0,9,0,0)]}))
    def test_layer(self):
        self.assertIsNone(edge_compare({(1,0):[(0,10,0,0)]},{(2,0):[(0,10,0,0)]}))
    def test_height(self):
        self.assertIsNone(edge_compare({(1,0):[(0,10,0,0)]},{(1,0):[(0,10,0,.001)]}))
if __name__=="__main__":unittest.main()
