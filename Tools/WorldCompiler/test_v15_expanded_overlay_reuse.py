import unittest
from audit_v15_expanded_overlay_reuse import (
    EXPANDED,FROZEN,SCENE,SUPPORT,assess,compare,rows,member_cells,classify_members,neighborhood)

class OverlayAuditTest(unittest.TestCase):
    def setUp(self):
        def row(k):
            r={f:"identical" for f in SUPPORT+SCENE}
            r.update(x=k[0],z=k[1],airIDs=[7],unresolvedMassingIDs=[])
            return r
        self.old={k:row(k) for k in FROZEN}
        self.new={k:row(k) for k in EXPANDED}
        self.old_components={7:{"id":7,"translatedY":1}}
        self.new_components={7:{"id":7,"translatedY":1}}
    def changes(self):
        return compare(self.old,self.new,self.old_components,self.new_components)
    def test_complete_domains(self):
        self.assertEqual(len(FROZEN),81)
        self.assertEqual(len(EXPANDED),110)
        self.assertEqual(len(EXPANDED-FROZEN),29)
        self.assertEqual(len(neighborhood((0,0))),9)
        self.assertEqual(set(rows(list(self.new.values()),EXPANDED)),EXPANDED)
        with self.assertRaises(ValueError):
            rows(list(self.new.values())[:-1],EXPANDED)
        with self.assertRaises(ValueError):
            rows(list(self.new.values())+[self.new[(0,0)]],EXPANDED)
    def test_exact_parity(self):
        a,b=self.changes()
        self.assertEqual(assess((0,0),a,b,True),"exact-local-parity-candidate")
        self.assertEqual(assess((4,0),a,b,True),"boundary-realignment")
        self.assertEqual(assess((5,0),a,b,True),"new-cell-no-frozen-overlay")
        self.assertEqual(sum(assess(k,a,b,True)=="exact-local-parity-candidate" for k in EXPANDED),49)
    def test_neighbor_contact_change(self):
        self.new[(1,1)]["sourceContactSHA256"]="changed"
        a,b=self.changes()
        self.assertEqual(assess((0,0),a,b,False),"support-realignment")
        self.assertEqual(assess((-2,-2),a,b,True),"exact-local-parity-candidate")
    def test_scene_change_does_not_waive_solid_check(self):
        self.new[(1,0)]["groundIDs"]=[9]
        a,b=self.changes()
        self.assertEqual(assess((0,0),a,b,False),"exact-local-parity-candidate")
        self.assertEqual(assess((0,0),a,b,True),"scene-realignment")
    def test_component_transform_change(self):
        self.new_components[7]["translatedY"]=2
        a,b=self.changes()
        self.assertEqual(b[(0,0)],["component:7"])
        self.assertEqual(assess((0,0),a,b,True),"scene-realignment")
    def test_membership_rejection(self):
        for value in [[[0,0],[0,0]],[[5,0]],[[0.0,0]],[[0]]]:
            with self.assertRaises(ValueError):
                member_cells(value)
        with self.assertRaises(ValueError):
            classify_members(set(),{})
        self.assertEqual(classify_members({(0,0),(1,0)},{(0,0):"exact-local-parity-candidate",
            (1,0):"scene-realignment"}),["scene-realignment"])

if __name__=="__main__":
    unittest.main()
