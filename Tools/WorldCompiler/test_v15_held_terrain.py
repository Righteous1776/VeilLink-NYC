import unittest
import numpy as np
from shapely.geometry import box
from audit_v15_held_terrain import exact_faces,overlap_metrics
class HeldTerrain(unittest.TestCase):
    def test_exact_counts(self):
        a=np.ones((64,64),dtype=np.uint8)
        e=np.ones((64,64,4),dtype=np.uint8)
        self.assertEqual(exact_faces(a,e),8192)
        a[0,0]=2;e[0,0]=2;e[0,1,0]=2;e[1,0,2]=2
        self.assertGreater(exact_faces(a,e),8192)
    def test_support(self):
        p=np.array([[0,0],[1,1],[2,2],[3,3]])
        v=np.array([.01,.2,.3,.4])
        r=overlap_metrics(p,v,[box(0,0,1,1),box(1,1,2,2)],["road-surface","sidewalk"])
        self.assertEqual(r["coveredSamples"],3)
        self.assertEqual(r["overLimitCovered"],2)
        self.assertEqual(r["overLimitOutside"],1)
        self.assertEqual(r["families"]["road-surface"]["overLimit"],1)
    def test_empty_support(self):
        r=overlap_metrics(np.array([[1,1]]),np.array([.2]),[],[])
        self.assertEqual(r["overLimitOutside"],1)
        self.assertIsNone(r["maximumCoveredDisplacement"])
if __name__=="__main__":unittest.main()
