import unittest
from build_v15_expanded_world_handoff import handoff_cell,sources_in_domain
from types import SimpleNamespace
from shapely.geometry import box

class HandoffTests(unittest.TestCase):
    def test_candidate_not_authority(self):
        r=handoff_cell((1,2),dict(sha256="terrain"),
            dict(roadGeometrySHA256="road",contactSHA256="contact",foundationSHA256="foundation",contextSHA256="context"),
            {3,4},set(),0)
        self.assertTrue(r["geometryCandidate"])
        self.assertFalse(r["runtimeQualified"])
        self.assertFalse(r["parkingQualified"])
        self.assertIn("parcel-envelope-and-access",r["blockers"])
    def test_unresolved_membership(self):
        masses={1:SimpleNamespace(footprint=lambda:box(1,1,3,3)),
                2:SimpleNamespace(footprint=lambda:box(62,1,66,3)),
                3:SimpleNamespace(footprint=lambda:box(500,500,501,501))}
        membership={1:{(0,0)},2:{(0,0),(1,0)},3:{(0,0)}}
        good,held=sources_in_domain(masses,membership,box(0,0,128,64),{(0,0),(1,0)},{1})
        self.assertEqual(good[(0,0)],{1})
        self.assertEqual(held[(0,0)],{2})
        self.assertEqual(held[(1,0)],{2})
        r=handoff_cell((0,0),dict(sha256="terrain"),None,good[(0,0)],held[(0,0)],1)
        self.assertIn("unresolved-massing",r["blockers"])
        self.assertIn("unclassified-static",r["blockers"])
        self.assertFalse(r["geometryCandidate"])
if __name__=="__main__":unittest.main()
