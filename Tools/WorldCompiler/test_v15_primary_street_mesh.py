"""Exact source pose and immutable horizontal placement tests."""
import unittest
from types import SimpleNamespace
import numpy as np
from shapely.geometry import box

from build_v15_primary_street_mesh import replay_pose, parse_solid, require
from v15_urban_sources import sha
from v15_street_assets import Template, Pose


class PoseTests(unittest.TestCase):
    def setUp(self):
        self.matrix=np.eye(4)
        self.matrix[:3,3]=[5,0,6]
        vertices=np.asarray([[0,0,0],[.2,0,0],[0,1,.2]],dtype=np.float64)
        self.pose=Pose(9,Template(2,"fixture",vertices),self.matrix,123,b"")
        self.raw=np.asarray([*self.matrix.reshape(16,order="F"),123,0,0,0],dtype="<f4").tobytes()
        self.receipt=dict(offsetY=12,plane=None,x=5,z=6,supportError=0,targetMin=12)
        self.edit=self.make_edit()

    def make_edit(self,dx=0,dy=12):
        mat=self.matrix.copy()
        mat[0,3]+=dx;mat[1,3]+=dy
        data=np.asarray([*mat.reshape(16,order="F"),123,0,0,0],dtype="<f4")
        return dict(id=9,template=2,originalSHA256=sha(self.raw),translatedSHA256=sha(data.tobytes()),
                    matrix=data[:16].astype(float).tolist(),rgb=123,maximumPositionError=0)

    def test_valid(self):
        color,verts=replay_pose(self.pose,self.raw,self.edit,self.receipt)
        self.assertEqual(color,123)
        self.assertTrue(np.array_equal(verts.reshape(-1,3),self.pose.world()+[0,12,0]))

    def test_horizontal_edit_rejected(self):
        with self.assertRaises(ValueError):
            replay_pose(self.pose,self.raw,self.make_edit(dx=1),self.receipt)

    def test_wrong_height_rejected(self):
        with self.assertRaises(ValueError):
            replay_pose(self.pose,self.raw,self.make_edit(dy=13),self.receipt)

    def test_source_digest_rejected(self):
        with self.assertRaises(ValueError):
            replay_pose(self.pose,self.raw,dict(self.edit,originalSHA256="bad"),self.receipt)

    def test_translated_digest_rejected(self):
        with self.assertRaises(ValueError):
            replay_pose(self.pose,self.raw,dict(self.edit,translatedSHA256="bad"),self.receipt)

    def test_color_rejected(self):
        with self.assertRaises(ValueError):
            replay_pose(self.pose,self.raw,dict(self.edit,rgb=124),self.receipt)

    def test_plate_no_collision(self):
        prop=SimpleNamespace(plate=True)
        self.assertIsNone(parse_solid(prop,dict(obstacle=None,plane={},collisionCells=[]),[]))
        with self.assertRaises(ValueError):
            parse_solid(prop,dict(obstacle=[0]*7,plane={},collisionCells=[]),[])

    def test_solid_membership(self):
        prop=SimpleNamespace(plate=False,base_shape=lambda:box(5,6,5.25,6.25))
        v=np.array([[[5,12,6],[5.25,12,6],[5,13,6.25]]])
        row=dict(obstacle=[5.125,6.125,.125,.125,0.,12.,13.],plane=None,
                 targetMin=12,collisionCells=[[0,0]])
        self.assertEqual(parse_solid(prop,row,[(123,v)]),tuple(row["obstacle"]))
        with self.assertRaises(ValueError):
            parse_solid(prop,dict(row,collisionCells=[]),[(123,v)])


if __name__=="__main__":
    unittest.main()
