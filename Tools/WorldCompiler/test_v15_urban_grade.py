import unittest
from types import SimpleNamespace
from shapely.geometry import box, Polygon
from v15_urban_sources import Mass, LotDomains, Spatial, polygon
from v15_urban_grade import Survey, classify, connected_building_components, district_groups

def mass(i,x=0,z=0,y=5,w=4,h=10,d=4,r=0):
    return Mass(i,0,x,y,z,w,h,d,r,.5,0,0,"0"*64)

class GradeTest(unittest.TestCase):
    def setUp(self):
        self.survey=Survey({(x,z):1000+x*10+z*5 for x in range(-20,21) for z in range(-20,21)})
        keys=["city-config.js","city-grid.js","nyc-geodata.js","buildings.js"]
        self.provenance={k:"0"*64 for k in keys}
        self.domains=LotDomains(dict(schema="nyc-v15-buildable-domains.v1",status="game-authoring-domains",sourceProvenance=self.provenance,
            blocks=[dict(id=1,park=0,median=False,curb=[[-15,-15],[15,-15],[15,15],[-15,15]],lots=[[[-12,-12],[12,-12],[12,12],[-12,12]]])]),self.provenance)
        self.empty=Spatial([])

    def grade(self,masses,roads=None,lanes=None,protected=None,limit=1.5):
        return classify(masses,self.domains,roads or self.empty,lanes or self.empty,self.empty,protected or self.empty,self.survey,limit)

    def test_level(self):
        groups,rows=self.grade({1:mass(1)})
        self.assertEqual(len(groups),1)
        g=groups[0]
        self.assertAlmostEqual(g.level,10)
        self.assertAlmostEqual(g.low,9.7)
        self.assertAlmostEqual(g.high,10.3)
        self.assertEqual(g.ground_ids,[1])
        self.assertEqual(rows[0]["status"],"level-group-candidate")

    def test_stack(self):
        a,b=mass(1),mass(2,y=15,w=3,d=3)
        groups,rows=self.grade({1:a,2:b})
        self.assertEqual(len(groups),1)
        self.assertEqual([m.id for m in groups[0].members],[1,2])
        self.assertEqual(groups[0].ground_ids,[1])
        self.assertEqual((a.top+groups[0].offset),(b.base+groups[0].offset))

    def test_horizontal_neighbors(self):
        groups,_=connected_building_components({1:mass(1,x=-2),2:mass(2,x=2)})
        self.assertEqual(len(groups),2)

    def test_elevated_only(self):
        groups,rows=self.grade({1:mass(1,y=15)})
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"unsupported-elevated-component-review")

    def test_road_protection(self):
        groups,rows=self.grade({1:mass(1)},roads=Spatial([(0,box(1,-2,4,2))]))
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"known-width-road-overlap-review")

    def test_lane_protection(self):
        groups,rows=self.grade({1:mass(1)},lanes=Spatial([(0,box(1,-2,4,2))]))
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"authored-lane-overlap-review")

    def test_lot_boundary(self):
        groups,rows=self.grade({1:mass(1,x=11)})
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"outside-single-buildable-domain-review")

    def test_protected_structure(self):
        groups,rows=self.grade({1:mass(1)},protected=Spatial([(0,box(-1,-1,1,1))]))
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"protected-structure-review")

    def test_slope_policy(self):
        groups,rows=self.grade({1:mass(1)},limit=.1)
        self.assertFalse(groups)
        self.assertEqual(rows[0]["status"],"terrace-basement-review")

    def test_rotated_and_polygon_hole(self):
        p=Polygon([(-3,-3),(3,-3),(3,3),(-3,3)],holes=[[(-1,-1),(-1,1),(1,1),(1,-1)]])
        low,high,mean=self.survey.footprint_stats(p)
        self.assertAlmostEqual(mean,10)
        self.assertAlmostEqual(low,9.55)
        self.assertAlmostEqual(high,10.45)
        groups,_=self.grade({1:mass(1,r=.4)})
        self.assertEqual(len(groups),1)

    def test_edge_partition(self):
        pts=self.survey.edge((-.7,-.1),(3.2,1.3))
        self.assertGreater(len(pts),5)
        for x,y,z in pts:
            self.assertAlmostEqual(y,10+x*.1+z*.05)

    def test_invalid_polygon(self):
        with self.assertRaises(ValueError):
            polygon([(0,0),(1,1),(0,1),(1,0)])

if __name__=="__main__":
    unittest.main()
