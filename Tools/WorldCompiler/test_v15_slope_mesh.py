import unittest
import numpy as np
from shapely.geometry import box,Polygon
from shapely.ops import unary_union

from v15_urban_sources import Mass
from v15_urban_grade import Survey
from v15_slope_grade import design
from v15_slope_mesh import SlopeMesh,lines,edge_segments
from v15_urban_mesh import CellMesh,PAD_RGB,FOUNDATION_RGB

def mass(i,x,z,base,w=4,d=4):
    return Mass(i,0,x,5+base,z,w,10,d,0,.5,0,0,"0"*64)

class SlopeMeshTest(unittest.TestCase):
    def setUp(self):
        self.survey=Survey({(x,z):1000+20*x+5*z for x in range(-10,75) for z in range(-10,75)})

    def mesh(self,x=20,z=20):
        a,b=mass(1,x-1,z,0),mass(2,x+1,z,.25)
        g,r=design(self.survey,[a,b],1)
        self.assertIsNotNone(g)
        return SlopeMesh(g,r)

    def test_boundary(self):
        m=self.mesh()
        self.assertEqual(len(m.sections),2)
        self.assertEqual(len(m.steps),1)
        self.assertAlmostEqual(m.steps[0].high-m.steps[0].low,.25,places=5)
        self.assertAlmostEqual(m.steps[0].line.length,4)
        self.assertAlmostEqual(unary_union([s.exterior for s in m.sections]).length,m.group.footprint.length)

    def test_level_top(self):
        mesh=self.mesh()
        c=CellMesh(0,0)
        mesh.emit(c,self.survey)
        rows=np.frombuffer(c.visual,dtype="<f4").reshape(-1,3,4)
        pad=rows[rows[:,0,3]==PAD_RGB]
        self.assertTrue(len(pad))
        self.assertTrue(np.all(np.ptp(pad[:,:,1],axis=1)==0))
        levels=set(pad[:,0,1])
        self.assertEqual(len(levels),2)
        self.assertAlmostEqual(max(levels)-min(levels),.25,places=5)
        self.assertGreater(c.counters["skirt"],0)
        self.assertFalse(c.contact)

    def test_cross_cell(self):
        mesh=self.mesh(x=63.5,z=20)
        a,b=CellMesh(0,0),CellMesh(1,0)
        mesh.emit(a,self.survey);mesh.emit(b,self.survey)
        polys=[]
        for c in (a,b):
            rows=np.frombuffer(c.visual,dtype="<f4").reshape(-1,3,4)
            pad=rows[rows[:,0,3]==PAD_RGB].astype(np.float64)
            pad[:,:,0]+=c.x*64
            pad[:,:,2]+=c.z*64
            polys.extend(Polygon(t[:,[0,2]]) for t in pad)
            self.assertGreater(c.counters["pad"],0)
        self.assertAlmostEqual(unary_union(polys).area,mesh.group.footprint.area,places=4)

    def test_internal_step_wall(self):
        mesh=self.mesh()
        c=CellMesh(0,0)
        mesh.emit(c,self.survey)
        rows=np.frombuffer(c.visual,dtype="<f4").reshape(-1,3,4)
        step=mesh.steps[0]
        found=0
        for t in rows[rows[:,0,3]==FOUNDATION_RGB]:
            if np.min(t[:,1])>=step.low-1e-6 and np.max(t[:,1])<=step.high+1e-6 and np.ptp(t[:,1])>0:
                found+=1
        self.assertGreater(found,0)

    def test_reject_inconsistent_sections(self):
        mesh=self.mesh()
        g,r=design(self.survey,mesh.group.members,1)
        r["gradeSections"][0]["levelY"]+=1
        with self.assertRaisesRegex(ValueError,"section level"):
            SlopeMesh(g,r)

    def test_line_segments(self):
        from shapely.geometry import GeometryCollection,LineString,Point
        g=GeometryCollection([Point(0,0),LineString([(0,0),(1,0),(1,2)])])
        self.assertEqual(len(lines(g)),1)
        self.assertEqual(len(list(edge_segments(g))),2)

if __name__=="__main__":
    unittest.main()
