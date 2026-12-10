import tempfile
from pathlib import Path
from types import SimpleNamespace
import unittest
import numpy as np
from shapely.geometry import box

from align_v15_primary_street import ContactTile,move_pose,solid_membership
from v15_urban_sources import sha
from v15_street_support import Plane
from v15_street_assets import Template,Pose

class PrimaryStreetTests(unittest.TestCase):
    def test_contact_shortlist_exact_height(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td);(root/"Contact").mkdir()
            triangles=np.array([[[0,4,0],[0,4,8],[8,4,0]],
                                [[8,4,8],[8,4,0],[0,4,8]],
                                [[20,100,20],[20,100,21],[21,100,20]]],dtype="<f4")
            raw=triangles.tobytes()
            (root/"Contact"/"0_0.tri").write_bytes(raw)
            row=dict(contactTriangles=3,contactBytes=len(raw),contactFile="0_0.tri",contactSHA256=sha(raw))
            tile=ContactTile(root,row)
            self.assertEqual(tile.envelope(box(1,1,2,2)).range(),(4,4))
            with self.assertRaises(ValueError):tile.envelope(box(9,9,10,10))
            row["contactSHA256"]="0"*64
            with self.assertRaises(ValueError):ContactTile(root,row).load()

    def pose(self):
        m=np.eye(4);m[:3,3]=[8,0,12]
        t=Template(2,"fixture",np.array([[0,0,0],[1,0,0],[0,1,1]],dtype=float))
        p=Pose(9,t,m,0x123456,b"")
        raw=np.zeros(20,dtype="<f4");raw[:16]=m.reshape(16,order="F");raw[16]=p.rgb
        return p,raw.tobytes()

    def test_upright_transform(self):
        p,raw=self.pose()
        item=SimpleNamespace(prop=SimpleNamespace(anchor=(8,12)),support=dict(offset=3,plane=None,error=0))
        r=move_pose(p,raw,item)
        self.assertEqual(r["matrix"][13],3)
        self.assertEqual(r["matrix"][12],8)
        self.assertEqual(r["matrix"][14],12)
        self.assertEqual(r["rgb"],0x123456)

    def test_plate_transform(self):
        p,raw=self.pose()
        item=SimpleNamespace(prop=SimpleNamespace(anchor=(8,12)),
                             support=dict(offset=4,plane=Plane(.1,-.2,0),error=.005))
        result=move_pose(p,raw,item)
        self.assertAlmostEqual(result["matrix"][1],.1,places=6)
        self.assertAlmostEqual(result["matrix"][9],-.2,places=6)
        self.assertAlmostEqual(result["matrix"][13],4.005,places=5)
        self.assertLessEqual(result["maximumPositionError"],.0002)

    def test_collision_membership(self):
        self.assertEqual(solid_membership((64,32,.25,.25,0,3,4)),[[0,0],[1,0]])

if __name__=="__main__":unittest.main()
