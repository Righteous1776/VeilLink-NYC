import unittest
import struct
import numpy as np
from shapely.geometry import box
from v15_urban_sources import Spatial
from v15_street_support import SurfaceIndex
from v15_street_assets import Pose,Template,Prop,group_props
from v15_street_mesh import admit,StreetCell,HEADER,INSTANCE,SOLID,MAGIC

def floor(y,family):
    return SurfaceIndex([[(0,y,0),(64,y,64),(64,y,0)],[(0,y,0),(0,y,64),(64,y,64)]],[family,family])

def plate(ident=1,x=10,z=10):
    t=Template(0,"V14-Road-Manhole",np.array([[-.3,0,-.3],[.3,0,.3],[.3,0,-.3],[-.3,0,-.3],[-.3,0,.3],[.3,0,.3]],dtype=np.float64))
    m=np.eye(4);m[:3,3]=[x,.004,z]
    return Prop(ident,"manhole",(Pose(ident,t,m,0x303236,m.tobytes()),))

def pole(ident=2,x=10,z=10):
    pts=np.array([[-.1,0,-.1],[.1,0,.1],[.1,0,-.1],[-.1,0,-.1],[-.1,0,.1],[.1,0,.1],
                  [-.1,0,-.1],[-.1,3,-.1],[.1,3,-.1],[-.1,0,-.1],[.1,3,-.1],[.1,0,-.1]],dtype=np.float64)
    t=Template(0,"V14-Pedestrian-Post",pts)
    g=Template(1,"V14-Pedestrian-Globe",pts+np.array([0,3,0]))
    m=np.eye(4);m[:3,3]=[x,.22,z]
    return Prop(ident,"lamp",(Pose(ident,t,m,0x555555,m.tobytes()),Pose(ident+1,g,m,0xeeeeee,m.tobytes())))

class StreetMeshTest(unittest.TestCase):
    def setUp(self):
        self.empty=Spatial([])

    def admit(self,p,original,target,blocked=None,lanes=None,prior=None):
        return admit(p,original,target,blocked or self.empty,lanes or self.empty,self.empty,(31,31),prior or [])

    def test_plate(self):
        p=plate()
        a=self.admit(p,floor(0,"road-surface"),floor(12,"revised-contact"))
        self.assertIsNone(a.obstacle)
        self.assertAlmostEqual(a.support["offset"],12)
        cell=StreetCell(0,0)
        self.assertEqual(cell.add(a),2)
        b=cell.encode()
        self.assertEqual(HEADER.unpack_from(b),(MAGIC,0,0,2,1,0,0))
        self.assertEqual(len(b),HEADER.size+96+INSTANCE.size)
        self.assertEqual(INSTANCE.unpack_from(b,HEADER.size+96),(1,3,2))

    def test_lamp_pair(self):
        p=pole()
        props,held=group_props(list(p.members))
        self.assertFalse(held)
        self.assertEqual(len(props),1)
        self.assertEqual(props[0].kind,"lamp")
        a=self.admit(props[0],floor(.22,"sidewalk"),floor(12.22,"revised-contact"))
        self.assertAlmostEqual(a.support["offset"],12)
        self.assertIsNotNone(a.obstacle)
        cell=StreetCell(0,0)
        cell.add(a)
        blob=cell.encode()
        self.assertEqual(HEADER.unpack_from(blob)[5],1)
        self.assertEqual(len(blob),HEADER.size+cell.triangles*48+INSTANCE.size+SOLID.size)

    def test_unpaired(self):
        props,held=group_props([pole().members[0]])
        self.assertEqual(props,[])
        self.assertEqual(held,[2])

    def test_building_exclusion(self):
        with self.assertRaisesRegex(ValueError,"building"):
            self.admit(plate(),floor(0,"road-surface"),floor(12,"revised-contact"),blocked=Spatial([(0,box(9,9,11,11))]))

    def test_lane_exclusion(self):
        with self.assertRaisesRegex(ValueError,"travel corridor"):
            self.admit(pole(),floor(.22,"sidewalk"),floor(12,"revised-contact"),lanes=Spatial([(0,box(9,9,11,11))]))

    def test_prop_exclusion(self):
        with self.assertRaisesRegex(ValueError,"prop overlap"):
            self.admit(plate(),floor(0,"road-surface"),floor(12,"revised-contact"),prior=[box(9,9,11,11)])

    def test_wrong_material(self):
        with self.assertRaisesRegex(ValueError,"support family"):
            self.admit(plate(),floor(0,"sidewalk"),floor(12,"revised-contact"))

    def test_empty_cell(self):
        data=StreetCell(0,0).encode()
        self.assertEqual(HEADER.unpack_from(data),(MAGIC,0,0,0,0,0,0))

if __name__=="__main__":
    unittest.main()
