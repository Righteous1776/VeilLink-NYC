import unittest
import numpy as np
from audit_v15_expanded_contact_provenance import Support,seam_samples,reasons
class ContactProvenance(unittest.TestCase):
    def test_coverage(self):
        field=Support(np.array([[[0,3,0],[0,3,1],[1,3,0]]],dtype=np.float32))
        self.assertEqual(field.at([[0,0],[.2,.2],[.8,.8],[1.1,0]]).tolist(),[True,True,False,False])
    def test_seam(self):
        p=seam_samples((0,0),(0,1))
        self.assertEqual(p.shape,(2057,2))
        self.assertEqual(p[0].tolist(),[2,62])
        self.assertEqual(p[-1].tolist(),[62,66])
    def test_partition(self):
        a=np.array([False,True,True,True,True])
        b=np.array([False,False,False,False,True])
        c=np.array([False,True,False,False,False])
        d=np.array([False,False,True,False,False])
        r=reasons(a,b,c,d)
        self.assertEqual([r[k] for k in ("missingOriginal","removedInsideMask","removedNearMask","unexplainedOutsideMask")],[1,1,1,1])
if __name__=="__main__":unittest.main()
