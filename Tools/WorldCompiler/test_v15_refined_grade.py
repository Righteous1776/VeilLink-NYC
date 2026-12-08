import unittest
import numpy as np
from v15_smooth_surface import Surface
from v15_adaptive_smooth_mesh import choose_levels,pattern,edge_rates,build_tile,hessian_bound,boundaries

class RefinedGrade(unittest.TestCase):
    def test_refinement(self):
        b=np.array([.01,.12,2.,7.75,50.])
        np.testing.assert_array_equal(choose_levels(b),[1,4,8,8,8])
        np.testing.assert_array_equal(choose_levels(b,maximum=32),[1,4,16,32,32])
    def test_transition(self):
        for n in (1,2,4,8,16,32):
            for e in (n,32):
                q=pattern(n,e,32,n,e)
                self.assertTrue((q>=0).all() and (q<=64).all())
    def test_seam_refinement(self):
        s=Surface.from_nodes({(x,z):100+int((x==64 and z==30)*700) for x in range(129) for z in range(65)})
        b=hessian_bound(s);l=choose_levels(b,maximum=32);e=edge_rates(l)
        a,_=build_tile(s,l,e,0,0);c,_=build_tile(s,l,e,1,0)
        self.assertIsNotNone(a);self.assertIsNotNone(c)
        np.testing.assert_array_equal(boundaries(*a)["right"],boundaries(*c)["left"])
        self.assertGreater(int(l.max()),8)

if __name__=="__main__":unittest.main()
