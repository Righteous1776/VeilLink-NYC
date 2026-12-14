import unittest
from types import SimpleNamespace
from build_v15_expanded_ownership import static_partition,admit_delta
class Ownership(unittest.TestCase):
    def test_partition(self):
        self.assertEqual(static_partition(dict(count=5),[0,1,4],[2,3]),([[0,2],[4,1]],[[2,2]]))
        with self.assertRaises(ValueError):static_partition(dict(count=5),[0,1,4],[1,3])
    def test_delta(self):
        m=SimpleNamespace(y=3.,raw_hash="hash",material=0,x=1.,z=2.,width=4.,height=5.,depth=6.,yaw=0.,tone=.5,faces=12,seed=2.)
        row=dict(id=7,status="candidate-delta",members=[1],groundIDs=[1],offsetY=.5,terrainMin=1.)
        d=dict(records=[row]);groups={};owners={}
        self.assertEqual(admit_delta(d,groups,owners,{1:m},1,1),{1})
        self.assertEqual(owners[1]["translatedY"],3.5)
        self.assertTrue(owners[1]["ground"])
        with self.assertRaises(ValueError):admit_delta(d,groups,owners,{1:m},1,1)
if __name__=="__main__":unittest.main()
