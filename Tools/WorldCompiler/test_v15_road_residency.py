import unittest
import numpy as np
from audit_v15_road_residency import exact_contact,bin_memberships,budget_rows,BUDGET,STAGING
class Residency(unittest.TestCase):
    def test_exact_only(self):
        t=np.array([[0,1,0],[0,1,1],[1,1,1]],dtype="<f4")
        a=np.stack([t,t,np.roll(t,1,axis=0),t.copy()])
        a[3,0,1]=np.nextafter(np.float32(1),np.float32(2))
        b=exact_contact(a)
        np.testing.assert_array_equal(b,a[[0,2,3]])
    def test_bins(self):
        t=np.array([[[7.9,1,7.9],[7.9,1,8.1],[8.1,1,8.1]]])
        self.assertEqual(bin_memberships(t,0,0).sum(),4)
    def test_budget_and_missing(self):
        rows=[dict(x=x,z=z,residentUpperEstimate=8*1024*1024) for x in range(-1,2) for z in range(-1,2)]
        a=budget_rows(rows)
        self.assertEqual(sum(r["status"]=="within-estimate" for r in a),1)
        self.assertEqual(sum(r["status"]=="missing-geometry" for r in a),48)
        for r in rows:r["residentUpperEstimate"]=BUDGET
        self.assertEqual(sum(r["status"]=="over-estimate" for r in budget_rows(rows)),1)
if __name__=="__main__":unittest.main()
