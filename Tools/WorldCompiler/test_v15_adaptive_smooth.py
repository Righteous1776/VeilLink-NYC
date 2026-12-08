import itertools
import unittest
import numpy as np
from v15_smooth_surface import Surface
from v15_adaptive_smooth_mesh import hessian_bound,choose_levels,edge_rates,pattern,build_tile,boundaries,TARGET

class AdaptiveTest(unittest.TestCase):
    def test_all_transition_patterns(self):
        count=0
        for n in (1,2,4,8):
            for edges in itertools.product([a for a in (1,2,4,8) if a>=n],repeat=4):
                p=pattern(n,*edges)
                self.assertGreaterEqual(len(p),2*n*n)
                count+=1
        self.assertEqual(count,354)

    def test_rates(self):
        levels=np.array([[1,8],[4,2]],dtype=np.uint8)
        e=edge_rates(levels)
        self.assertEqual(e[0,0,1],8)
        self.assertEqual(e[0,1,0],8)
        self.assertEqual(e[0,0,3],4)
        self.assertEqual(e[1,0,2],4)

    def test_plane(self):
        s=Surface.from_nodes({(x,z):100+2*x+3*z for x in range(5) for z in range(5)})
        b=hessian_bound(s)
        self.assertLess(float(b.max()),1e-12)
        self.assertTrue((choose_levels(b)==1).all())

    def test_levels(self):
        n=choose_levels(np.array([.02,.03,.11,.41,2.]))
        np.testing.assert_array_equal(n,[1,2,4,8,8])

    def test_adjacent_cells(self):
        s=Surface.from_nodes({(x,z):100+int((x==64 and z==30)*20) for x in range(129) for z in range(65)})
        b=hessian_bound(s);l=choose_levels(b);e=edge_rates(l)
        a,_=build_tile(s,l,e,0,0);q,_=build_tile(s,l,e,1,0)
        self.assertIsNotNone(a);self.assertIsNotNone(q)
        A,B=boundaries(*a),boundaries(*q)
        np.testing.assert_array_equal(A["right"],B["left"])
        self.assertGreater(len(A["right"]),64)

    def test_native_budget(self):
        s=Surface.from_nodes({(x,z):100 for x in range(65) for z in range(65)})
        l=np.full((64,64),8,dtype=np.uint8)
        a,n=build_tile(s,l,edge_rates(l),0,0)
        self.assertIsNone(a);self.assertGreater(n,131072)

if __name__=="__main__":unittest.main()
