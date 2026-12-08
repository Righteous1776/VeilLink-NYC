import unittest
import numpy as np
from compare_v15_curve_road_density import deltas

class Compare(unittest.TestCase):
    def test_constant_grade(self):
        p=[(3,i,i*.25,0) for i in range(5)]
        a=np.arange(5,dtype=float)*.1
        r=deltas(p,a,a,a)
        self.assertEqual(r.shape,(3,3))
        np.testing.assert_allclose(r,0,atol=1e-14)
    def test_gap(self):
        p=[(3,i,i*.25,0) for i in range(7)]
        a=np.arange(7,dtype=float)*.1
        b=a.copy();b[3]=-np.inf
        r=deltas(p,a,b,a)
        self.assertEqual(r.shape,(2,3))
    def test_known_jump(self):
        p=[(3,i,i*.25,0) for i in range(3)]
        r=deltas(p,np.array([0.,0.,.1]),np.array([0.,.025,.1]),np.array([0.,.05,.1]))
        np.testing.assert_allclose(r,[[.4,.2,0]],atol=1e-14)
    def test_no_cross_lane(self):
        p=[(3,0,0,0),(3,1,.25,0),(4,2,.5,0)]
        with self.assertRaises(ValueError):deltas(p,np.zeros(3),np.zeros(3),np.zeros(3))
if __name__=="__main__":unittest.main()
