import unittest
from audit_v15_expanded_recovery import reach,classify
class Recovery(unittest.TestCase):
    def test_full(self):
        keys={(x,z) for x in range(-5,6) for z in range(-5,5)}
        self.assertEqual(tuple(map(len,reach(keys,{}))),(72,72,72))
    def test_group_block(self):
        keys={(x,z) for x in range(-5,6) for z in range(-5,5)}
        self.assertEqual(len(reach(keys,{(5,4):{1,2}},{1})[1]),71)
        self.assertEqual(len(reach(keys,{(5,4):{1,2}},{1,2})[1]),72)
    def test_rejection(self):
        r={"status":"level-group-candidate"}
        self.assertEqual(classify(r,False,True),"outside-expanded-boundary")
        self.assertEqual(classify(r,True,False),"reconstruction-missing")
        self.assertEqual(classify(r,True,True),"grade-recheck")
        self.assertEqual(classify({"status":"protected-structure-review"},True,True),"protected-structure-review")
if __name__=="__main__":unittest.main()
