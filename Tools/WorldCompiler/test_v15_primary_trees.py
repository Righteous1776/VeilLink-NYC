import unittest
from types import SimpleNamespace
from copy import deepcopy
from shapely.geometry import box
from build_v15_primary_trees import validate_pose,validate_root
from v15_urban_sources import f32

class TreeTests(unittest.TestCase):
    def setUp(self):
        self.pose=dict(matrix=[1,0,0,0,0,1,0,0,0,0,1,0,10,0,10,1],
                       center=[10,3,10],types=[0,1,2],tint=[.2,.4,.1,0],tier=0)
        def translated(offset):
            p=deepcopy(self.pose)
            p["matrix"][13]=f32(offset)
            p["center"][1]=f32(3+offset)
            return p
        self.tree=SimpleNamespace(pose=self.pose,anchor=(10,10),translated=translated,
                                  trunk=lambda:box(9.75,9.75,10.25,10.25))
        self.row=dict(sourcePose=deepcopy(self.pose),pose=translated(12),
                      offsetY=12,x=10,z=10,targetMin=12,targetMax=12.02,
                      rootArea=.25,solid=[10,10,.25,.25,0,12,14],
                      collisionCells=[[0,0]])
    def test_valid(self):
        self.assertEqual(validate_pose(self.tree,self.row),self.row["pose"])
        self.assertEqual(validate_root(self.tree,self.row),tuple(self.row["solid"]))
    def test_horizontal(self):
        self.row["pose"]["matrix"][12]+=1
        with self.assertRaises(ValueError):validate_pose(self.tree,self.row)
    def test_lod(self):
        self.row["pose"]["types"][0]=5
        with self.assertRaises(ValueError):validate_pose(self.tree,self.row)
    def test_original(self):
        self.row["sourcePose"]["tint"][0]=1
        with self.assertRaises(ValueError):validate_pose(self.tree,self.row)
    def test_vertical(self):
        self.row["pose"]["center"][1]+=1
        with self.assertRaises(ValueError):validate_pose(self.tree,self.row)
    def test_canopy_collider(self):
        self.row["solid"][6]+=8
        with self.assertRaises(ValueError):validate_root(self.tree,self.row)
    def test_membership(self):
        self.row["collisionCells"]=[]
        with self.assertRaises(ValueError):validate_root(self.tree,self.row)
    def test_steep_root(self):
        self.row["targetMax"]=13
        with self.assertRaises(ValueError):validate_root(self.tree,self.row)
if __name__=="__main__":unittest.main()
