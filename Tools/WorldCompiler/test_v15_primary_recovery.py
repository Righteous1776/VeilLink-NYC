import unittest
from audit_v15_primary_recovery import disposition,reach

class RecoveryTests(unittest.TestCase):
    def test_cardinal_only(self):
        allowed,reached=reach({})
        self.assertEqual(len(allowed),49)
        self.assertEqual(allowed,reached)
    def test_group_atomicity(self):
        held={(-2,0):{10,11},(-2,1):{10}}
        a,r=reach(held)
        self.assertNotIn((-1,0),a)
        self.assertNotIn((-1,0),reach(held,{10})[0])
        self.assertIn((-1,0),reach(held,{10,11})[0])
        self.assertLess(len(r),49)
    def test_boundary(self):
        row=dict(members=[1],status="level-group-candidate")
        self.assertEqual(disposition(row,row,False),"outside-frozen-domain")
        self.assertEqual(disposition(row,row,True),"accepted-group-missing-foundation")
    def test_protection(self):
        row=dict(members=[1,2],status="known-width-road-overlap-review")
        self.assertEqual(disposition(row,row,True),"travel-overlap-review")
        with self.assertRaises(ValueError):
            disposition(row,dict(row,members=[1]),True)
if __name__=="__main__":unittest.main()
