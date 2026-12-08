import unittest
import struct
from shapely.geometry import box,Polygon
from shapely.ops import unary_union
import numpy as np
from v15_urban_grade import Survey,GradedGroup
from v15_urban_mesh import (
    CellMesh,HEADER,MAGIC,GROUND_BOX,AIR_BOX,clip_solid_face,area3,height_on,projected,tessellate,quantize
)
from v15_urban_sources import Mass

class MeshTest(unittest.TestCase):
    def setUp(self):
        self.survey=Survey({(x,z):1000+x*2+z for x in range(-2,70) for z in range(-2,70)})

    def sample_group(self,x=16,z=16):
        m=Mass(1,0,x,5,z,4,10,6,.2,.5,0,0,"0"*64)
        p=m.footprint()
        low,high,mean=self.survey.footprint_stats(p)
        return GradedGroup(1,1,[m],[1],p,p,mean,mean,low,high,high-mean,mean-low)

    def test_clip_preserves_exterior(self):
        cell=CellMesh(0,0)
        tri=[(0,10,0),(8,10.8,8),(8,10.8,0)]
        mask=box(2,1,5,4)
        cell.surface_batch([tri],[0x777777],[True],mask,"road")
        self.assertAlmostEqual(cell.source_area,32)
        self.assertAlmostEqual(cell.removed_area,projected(tri).intersection(mask).area)
        self.assertAlmostEqual(cell.retained_area+cell.removed_area,32)
        rows=np.frombuffer(cell.visual,dtype="<f4").reshape(-1,3,4)
        for row in rows:
            p=Polygon([(float(v[0]),float(v[2])) for v in row])
            self.assertLess(p.intersection(mask).area,1e-4)
            for x,y,z,_ in row:
                self.assertAlmostEqual(float(y),10+float(x)*.1,places=4)
        self.assertTrue(cell.contact)

    def test_full_mask(self):
        cell=CellMesh(0,0)
        tri=[(0,0,0),(2,0,2),(2,0,0)]
        cell.surface_batch([tri],[0],[True],box(0,0,2,2),"road")
        self.assertFalse(cell.visual)
        self.assertAlmostEqual(cell.removed_area,2)

    def test_untouched_float32(self):
        cell=CellMesh(0,0)
        tri=[(0.12345,3,0),(2,3.1,2),(2,3.1,0)]
        cell.surface_batch([tri],[123],[True],box(6,6,7,7),"road")
        expected=b"".join(struct.pack("<4f",*p,123.) for p in tri)
        self.assertEqual(cell.visual,expected)

    def test_pad_foundation_and_obstacles(self):
        cell=CellMesh(0,0)
        group=self.sample_group()
        cell.pad(group,self.survey)
        cell.building(group.members[0],group)
        self.assertGreater(cell.counters["pad"],0)
        self.assertGreater(cell.counters["skirt"],0)
        self.assertGreater(cell.counters["building"],0)
        self.assertEqual(set(cell.ground_boxes),{1})
        self.assertEqual(set(cell.air_boxes),{1})
        self.assertAlmostEqual(cell.air_boxes[1][-1],10+group.offset,places=5)
        self.assertFalse(cell.contact)

    def test_cross_cell_building(self):
        group=self.sample_group(x=63)
        a,b=CellMesh(0,0),CellMesh(1,0)
        for c in (a,b):
            c.pad(group,self.survey)
            c.building(group.members[0],group)
        self.assertEqual(a.ground_boxes,b.ground_boxes)
        self.assertEqual(a.air_boxes,b.air_boxes)
        self.assertGreater(a.counters["building"],0)
        self.assertGreater(b.counters["building"],0)

    def test_hole_tessellation(self):
        p=Polygon([(0,0),(5,0),(5,5),(0,5)],holes=[[(1,1),(4,1),(4,4),(1,4)]])
        self.assertAlmostEqual(sum(Polygon(q).area for q in tessellate(p)),16)

    def test_vertical_face_split(self):
        t=[(63,2,2),(65,2,2),(65,10,2)]
        a=list(clip_solid_face(t,(0,0)))
        b=list(clip_solid_face(t,(64,0)))
        self.assertAlmostEqual(sum(area3(q) for q in a+b),area3(t))

    def test_contact_reference_format(self):
        cell=CellMesh(0,0)
        cell.surface_batch([[(0,2,0),(64,2,64),(64,2,0)],[(0,2,0),(0,2,64),(64,2,64)]],
                           [1,2],[True,True],Polygon(),"road")
        g=self.sample_group()
        cell.pad(g,self.survey)
        cell.building(g.members[0],g)
        blob=cell.finish()
        magic,x,z,n,c,b,a,building,pad=HEADER.unpack_from(blob)
        self.assertEqual((magic,x,z,c,b,a),(MAGIC,0,0,2,1,1))
        self.assertEqual(len(blob),HEADER.size+n*48+c*4+b*GROUND_BOX.size+a*AIR_BOX.size)
        self.assertEqual(struct.unpack_from("<2I",blob,HEADER.size+n*48),(0,1))

    def test_spawn_excludes_buildings(self):
        cell=CellMesh(0,0)
        cell.surface_batch([[(0,2,0),(64,2,64),(64,2,0)],[(0,2,0),(0,2,64),(64,2,64)]],
                           [1,2],[True,True],Polygon(),"road")
        g=self.sample_group(x=32,z=32)
        cell.building(g.members[0],g)
        x,z=cell.spawn()
        self.assertGreater(g.footprint.distance(__import__("shapely").Point(x,z)),1.5)

if __name__=="__main__":
    unittest.main()
