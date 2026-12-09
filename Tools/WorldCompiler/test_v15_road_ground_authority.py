import unittest
import numpy as np
from assemble_v15_road_ground_authority import candidate_bound, same_boundary, generic_topology, rows_by_cell

class AuthorityTests(unittest.TestCase):
    def setUp(self):
        self.recovered=dict(classification="approved-reused",sha256="a",
                            continuousSourceDisplacementBound=.10)
        self.grade=dict(status="within-analytic-mesh-bound",file="0_0.adp",
                        sourceRefinedCellSHA256="a",maximumCertifiedDelta=.004,
                        maximumCertifiedGrade=.007,triangles=100)
    def test_composed(self):
        b,r=candidate_bound(self.recovered,self.grade)
        self.assertAlmostEqual(b,.10401)
        self.assertIsNone(r)
    def test_changed_parent(self):
        self.recovered["classification"]="held-rebuilt"
        self.assertEqual(candidate_bound(self.recovered,self.grade)[1],"recovered-parent-changed")
    def test_wrong_digest(self):
        self.grade["sourceRefinedCellSHA256"]="b"
        self.assertEqual(candidate_bound(self.recovered,self.grade)[1],"grade-parent-digest")
    def test_composed_cap(self):
        self.recovered["continuousSourceDisplacementBound"]=.119
        self.assertEqual(candidate_bound(self.recovered,self.grade)[1],"composed-source-limit")
    def test_gradient_cap(self):
        self.grade["maximumCertifiedGrade"]=.009
        self.assertEqual(candidate_bound(self.recovered,self.grade)[1],"grade-certificate-limit")
    def test_nan(self):
        self.grade["maximumCertifiedDelta"]=float("nan")
        with self.assertRaises(ValueError):candidate_bound(self.recovered,self.grade)
    def test_edge_signature(self):
        a=({"left":np.array([[0,64]])},{(0,0):1.0})
        b=({"left":np.array([[0,64]])},{(0,0):1.0})
        self.assertTrue(same_boundary(a,b))
        b[1][0,0]=1.001
        self.assertFalse(same_boundary(a,b))
    def test_large_triangles_and_missing_face(self):
        v=np.array([[0,0,0],[0,1,64],[64,2,64],[64,1,0]],dtype=float)
        t=np.array([[0,1,2],[0,2,3]])
        generic_topology(v,t)
        with self.assertRaises(ValueError):generic_topology(v,t[:1])
    def test_coverage(self):
        rows=[dict(x=x,z=z) for x in range(-4,5) for z in range(-4,5)]
        self.assertEqual(len(rows_by_cell(dict(cells=rows),"test")),81)
        with self.assertRaises(ValueError):rows_by_cell(dict(cells=rows[:-1]),"test")

if __name__=="__main__":unittest.main()
