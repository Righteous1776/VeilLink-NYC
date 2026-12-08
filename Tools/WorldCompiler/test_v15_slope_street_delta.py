import unittest
from copy import deepcopy
from v15_slope_street_delta_test_support import record
from verify_v15_slope_street_delta import same_transform

class DeltaTest(unittest.TestCase):
    def test_same(self):
        a=record()
        self.assertTrue(same_transform(a,deepcopy(a)))

    def test_y_changed(self):
        a=record();b=deepcopy(a);b["offsetY"]+=.001
        self.assertFalse(same_transform(a,b))

    def test_x_changed(self):
        a=record();b=deepcopy(a);b["x"]+=.001
        with self.assertRaisesRegex(ValueError,"anchor"):
            same_transform(a,b)

    def test_source_changed(self):
        a=record();b=deepcopy(a);b["sourcePoseIDs"]=[2]
        with self.assertRaisesRegex(ValueError,"source identity"):
            same_transform(a,b)

    def test_plane_changed(self):
        a=record();b=deepcopy(a);b["plane"]["dx"]+=.01
        self.assertFalse(same_transform(a,b))

    def test_plane_rounding(self):
        a=record();b=deepcopy(a);b["plane"]["dx"]+=1e-10
        self.assertTrue(same_transform(a,b))

    def test_obstacle_changed(self):
        a=record();a["plane"]=None;a["obstacle"]=[1,2,.1,.1,0,3,6]
        b=deepcopy(a);b["obstacle"][6]+=.1
        self.assertFalse(same_transform(a,b))

    def test_obstacle_type_changed(self):
        a=record();b=deepcopy(a);b["obstacle"]=[1,2,.1,.1,0,3,6]
        self.assertFalse(same_transform(a,b))

if __name__=="__main__":
    unittest.main()
