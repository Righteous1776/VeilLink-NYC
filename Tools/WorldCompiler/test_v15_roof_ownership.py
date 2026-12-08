import unittest
import struct
import numpy as np
from shapely.geometry import box
from v15_urban_sources import Mass
from v15_roof_ownership import DetailPose,Assembly,RoofOwners,assemble,SPECS

def mass(i=1,x=0,z=0,base=0,top=20,width=10,depth=10):
    return Mass(i,0,x,(base+top)/2,z,width,top-base,depth,0,.5,0,0,"0"*64)

def pose(i,name,x=0,z=0,y=21,sx=2,sy=2,sz=2):
    m=np.eye(4)
    m[:3,3]=[x,y,z]
    m[0,0]=sx;m[1,1]=sy;m[2,2]=sz
    vertices=np.array([[a,b,c,0] for a in (-.5,.5) for b in (-.5,.5) for c in (-.5,.5)],dtype=float)
    _,mat,rgb=SPECS[name]
    raw=struct.pack("<20f",*m.flatten(order="F"),rgb,mat,0,0)
    return DetailPose(i,0,name,m,vertices,raw)

class RoofTest(unittest.TestCase):
    def owner(self,ms,active=(1,)):
        return RoofOwners({m.id:m for m in ms},set(active),{i:(1,12.5) for i in active},box(-30,-30,30,30))

    def test_hvac(self):
        p=pose(10,"Architecture-HVAC")
        a=Assembly(10,"hvac",(p,))
        i,g,offset,shape,lo,hi=self.owner([mass()]).choose(a)
        self.assertEqual((i,g,offset),(1,1,12.5))
        self.assertEqual(lo,20)
        self.assertEqual(hi,22)
        b=p.translated(offset)
        self.assertEqual(struct.unpack_from("<f",b,52)[0],33.5)
        self.assertEqual(b[:52],p.raw[:52])
        self.assertEqual(b[56:],p.raw[56:])

    def test_cornice(self):
        # .6 m on each edge, as authored in corniceReach.
        p=pose(10,"Architecture-Cornice",y=19.4,sx=11.2,sy=1,sz=11.2)
        i,*_=self.owner([mass()]).choose(Assembly(10,"cornice",(p,)))
        self.assertEqual(i,1)

    def test_party_wall_edges(self):
        # left -.03, right .6, front/rear 0
        p=pose(10,"Architecture-Cornice",x=.315,y=19.4,sx=10.57,sy=1,sz=10)
        i,*_=self.owner([mass()]).choose(Assembly(10,"cornice",(p,)))
        self.assertEqual(i,1)

    def test_non_source_edge(self):
        p=pose(10,"Architecture-Cornice",x=0,y=19.4,sx=10.5,sy=1,sz=10)
        with self.assertRaisesRegex(ValueError,"original roof"):
            self.owner([mass()]).choose(Assembly(10,"cornice",(p,)))

    def test_overhang(self):
        p=pose(10,"Architecture-Cornice",y=19.4,sx=14,sy=1,sz=11)
        with self.assertRaisesRegex(ValueError,"original roof"):
            self.owner([mass()]).choose(Assembly(10,"cornice",(p,)))

    def test_missing_owner(self):
        p=pose(10,"Architecture-HVAC")
        with self.assertRaisesRegex(ValueError,"not admitted"):
            self.owner([mass()],active=()).choose(Assembly(10,"hvac",(p,)))

    def test_ambiguous(self):
        p=pose(10,"Architecture-HVAC")
        with self.assertRaisesRegex(ValueError,"ambiguous"):
            self.owner([mass(),mass(2)]).choose(Assembly(10,"hvac",(p,)))

    def test_above_volume(self):
        p=pose(10,"Architecture-HVAC")
        with self.assertRaisesRegex(ValueError,"other original"):
            self.owner([mass(),mass(2,base=20,top=30)]).choose(Assembly(10,"hvac",(p,)))

    def test_tower_group(self):
        a=pose(1,"Architecture-WaterTowerTrestle",y=21.3,sx=1,sy=1,sz=1)
        b=pose(2,"Architecture-WaterTowerBarrel",y=24.2,sx=1,sy=1,sz=1)
        c=pose(3,"Architecture-WaterTowerRoof",y=26.7,sx=1,sy=1,sz=1)
        groups,held=assemble([c,b,a])
        self.assertEqual(len(groups),1)
        self.assertEqual(groups[0].kind,"water-tower")
        self.assertEqual(len(groups[0].poses),3)
        self.assertFalse(held)
        self.assertEqual(assemble([a,b])[1],[1,2])

    def test_tower_different_roof(self):
        a=pose(1,"Architecture-WaterTowerTrestle",y=21.3)
        b=pose(2,"Architecture-WaterTowerBarrel",y=34.2)
        c=pose(3,"Architecture-WaterTowerRoof",y=26.7)
        self.assertEqual(assemble([a,b,c])[1],[1,2,3])

if __name__=="__main__":
    unittest.main()
