import importlib.util
import math
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location("audit",ROOT/"Tools/CI/audit-v15-pickup-wheel-clearance.py")
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)

class EnvelopeTests(unittest.TestCase):
    def test_inside(self):
        tri=((0,0,0),(0,.2,0),(0,0,.2))
        self.assertAlmostEqual(a.clipped_area(tri,a.envelope_planes(-.1,.1,.4)),.02)
    def test_outside(self):
        tri=((.2,0,0),(.2,.2,0),(.2,0,.2))
        self.assertEqual(a.clipped_area(tri,a.envelope_planes(-.1,.1,.4)),0)
    def test_crossing_no_inside_vertices(self):
        tri=((0,-1,0),(0,1,0),(0,0,1))
        area=a.clipped_area(tri,a.envelope_planes(-.1,.1,.4))
        self.assertGreater(area,.24);self.assertLess(area,.27)
    def test_yaw_inverse(self):
        angle=.47;hub=(2,3,4);x,y,z=.1,.2,.3
        c,s=math.cos(angle),math.sin(angle)
        p=(hub[0]+c*x+s*z,hub[1]+y,hub[2]-s*x+c*z)
        for u,v in zip(a.local(p,hub,angle),(x,y,z)):self.assertAlmostEqual(u,v)
    def test_ackermann(self):
        for steer in (.12,.24,.48):
            l=a.steering_angle(steer,3.46,.91,True)
            r=a.steering_angle(steer,3.46,-.91,True)
            self.assertLess(l,0);self.assertLess(r,0)
            self.assertGreater(abs(r),abs(l))
            self.assertAlmostEqual(l,-a.steering_angle(-steer,3.46,-.91,True))
            self.assertEqual(a.steering_angle(steer,3.46,.91,False),0)
    def test_surface_measure(self):
        inside=((0,0,0),(0,.2,0),(0,0,.2))
        outside=((10,0,0),(10,.2,0),(10,0,.2))
        body=[(i,t,a.bounds(t)) for i,t in enumerate((inside,outside))]
        points=[(-.1,.4,0),(.1,-.4,0),(.1,0,.4)]
        result=a.measure(body,points,(0,0,0),0)
        self.assertEqual(result["intersectingBodyFaces"],1)
        self.assertAlmostEqual(result["bodySurfaceInsideEnvelopeM2"],.02)
        self.assertEqual(result["largestFaceOrdinals"],[0])
if __name__=="__main__":unittest.main()
