import unittest
from shapely.geometry import Polygon,box
from v15_urban_sources import Mass
from v15_urban_grade import Survey
from v15_slope_grade import (Section,SectionSurface,partition_ground,design,section_shapes,affine_piece)

def mass(i,x=0,z=0,base=0,w=4,d=4,h=10):
    return Mass(i,0,x,base+h/2,z,w,h,d,0,.5,0,0,"0"*64)

class SlopeGradeTest(unittest.TestCase):
    def setUp(self):
        self.survey=Survey({(x,z):1000+50*x for x in range(-30,31) for z in range(-30,31)})

    def test_exact_volume(self):
        s=Section(0,box(-2,-2,2,2),(0,))
        surface=SectionSurface.sample(self.survey,s)
        self.assertAlmostEqual(surface.low,9)
        self.assertAlmostEqual(surface.high,11)
        r=surface.volumes(10)
        self.assertAlmostEqual(r.cut,4)
        self.assertAlmostEqual(r.fill,4)
        self.assertAlmostEqual(r.max_cut,1)
        self.assertAlmostEqual(r.max_fill,1)

    def test_flat_volume(self):
        survey=Survey({(x,z):1000 for x in range(-3,4) for z in range(-3,4)})
        s=SectionSurface.sample(survey,Section(0,box(-2,-2,2,2),(1,)))
        r=s.volumes(10)
        self.assertAlmostEqual(r.cut,0)
        self.assertAlmostEqual(r.fill,0)
        r=s.volumes(11)
        self.assertAlmostEqual(r.fill,16)

    def test_partition_step(self):
        a,b=mass(1,x=-1,base=0),mass(2,x=1,base=.25)
        base,sections,shape=partition_ground([a,b])
        self.assertEqual(len(base),2)
        self.assertEqual(len(sections),2)
        self.assertEqual(sections[0].base,0)
        self.assertEqual(sections[1].base,.25)
        self.assertAlmostEqual(shape.area,24)
        self.assertAlmostEqual(sections[0].shape.intersection(sections[1].shape).area,0)
        self.assertAlmostEqual(sum(s.shape.area for s in sections),24)

    def test_preserve_building_stack(self):
        a,b=mass(1,w=8),mass(2,base=10,w=4,h=6)
        g,r=design(self.survey,[a,b],2)
        self.assertIsNotNone(g)
        self.assertEqual(g.ground_ids,[1])
        self.assertAlmostEqual(a.top+g.offset,b.base+g.offset)
        self.assertAlmostEqual(g.offset,10)
        self.assertAlmostEqual(g.cut,2)
        self.assertAlmostEqual(g.fill,2)
        self.assertEqual(len(section_shapes(r)),1)

    def test_stepped_levels(self):
        a,b=mass(1,x=-1),mass(2,x=1,base=.25)
        g,r=design(self.survey,[a,b],2)
        self.assertIsNotNone(g)
        levels=section_shapes(r)
        self.assertEqual(len(levels),2)
        self.assertAlmostEqual(levels[1][0]-levels[0][0],.25,places=5)
        self.assertAlmostEqual(sum(p.area for _,p in levels),g.footprint.area)

    def test_relief_review(self):
        g,r=design(self.survey,[mass(1,w=20)],1)
        self.assertIsNone(g)
        self.assertEqual(r["reason"],"relief-exceeds-diagnostic-limit")

    def test_volume_review(self):
        survey=Survey({(x,z):1000+(250 if x>=0 else -250) for x in range(-20,21) for z in range(-20,21)})
        g,r=design(survey,[mass(1,w=12)],1)
        self.assertIsNone(g)
        self.assertEqual(r["reason"],"displacement-volume-review")

    def test_hole_integration(self):
        g=Polygon([(-3,-3),(3,-3),(3,3),(-3,3)],holes=[[(-1,-1),(-1,1),(1,1),(1,-1)]])
        s=SectionSurface.sample(self.survey,Section(0,g,(1,)))
        r=s.volumes(10)
        self.assertAlmostEqual(r.cut,13)
        self.assertAlmostEqual(r.fill,13)

    def test_unsupported_level(self):
        with self.assertRaisesRegex(ValueError,"missing original ground"):
            partition_ground([mass(1,base=3)])

if __name__=="__main__":
    unittest.main()
