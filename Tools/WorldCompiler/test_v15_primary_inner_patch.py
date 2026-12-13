import unittest
from build_v15_primary_inner_patch import merge_foundations
from reconcile_v15_foundation_authority import encode
from v15_urban_mesh import CellMesh

class MergeTests(unittest.TestCase):
    def fixture(self,ident,x):
        c=CellMesh(0,0)
        c.add([(x,4,1),(x,4,2),(x+1,4,1)],0xaaaaaa,"pad")
        c.ground_boxes[ident]=(x,1,.5,.5,0)
        c.air_boxes[ident]=(x,1,.5,.5,0,3,10)
        return encode(c)
    def test_merge(self):
        raw,v,g,a,m=merge_foundations((0,0),self.fixture(1,2),self.fixture(2,5))
        self.assertEqual(len(v),2)
        self.assertEqual(set(g),{1,2})
        self.assertEqual(set(a),{1,2})
        self.assertEqual(m["padTriangles"],2)
    def test_duplicate(self):
        with self.assertRaises(ValueError):merge_foundations((0,0),self.fixture(1,2),self.fixture(1,5))
if __name__=="__main__":unittest.main()
