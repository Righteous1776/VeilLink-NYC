import unittest
import numpy as np
from v15_smooth_surface import Surface,mesh_height,slope_jumps,profile

def make(fn,n=5):
    return Surface.from_nodes({(x,z):int(round(fn(x,z)*100)) for x in range(n) for z in range(n)})

class SmoothTest(unittest.TestCase):
    def test_plane(self):
        s=make(lambda x,z:3+.1*x+.2*z)
        x,z=np.meshgrid(np.linspace(0,4,41),np.linspace(0,4,41))
        y,gx,gz=s.evaluate(x,z)
        np.testing.assert_allclose(y,3+.1*x+.2*z,atol=1e-12)
        np.testing.assert_allclose(gx,.1,atol=1e-12)
        np.testing.assert_allclose(gz,.2,atol=1e-12)

    def test_peak_bounds(self):
        s=make(lambda x,z:3+(x==2 and z==2)*1.5)
        self.assertLessEqual(s.control_bounds(),1e-12)
        x,z=np.meshgrid(np.linspace(0,4,101),np.linspace(0,4,101))
        y,*_=s.evaluate(x,z)
        self.assertGreaterEqual(y.min(),3-1e-12)
        self.assertLessEqual(y.max(),4.5+1e-12)

    def test_exact_nodes(self):
        s=make(lambda x,z:2+.12*x*x-.09*z*z+.05*x*z)
        x,z=np.meshgrid(np.arange(5),np.arange(5))
        np.testing.assert_allclose(s.evaluate(x,z)[0],s.h,atol=1e-12)

    def test_shared_derivative(self):
        s=make(lambda x,z:2+.12*x*x-.09*z*z+.05*x*z)
        t=np.linspace(0,1,101)
        for j in range(4):
            for i in range(3):
                for a,b in zip(s.evaluate_patch(i,j,1,t),s.evaluate_patch(i+1,j,0,t)):
                    np.testing.assert_allclose(a,b,atol=1e-12)
        for j in range(3):
            for i in range(4):
                for a,b in zip(s.evaluate_patch(i,j,t,1),s.evaluate_patch(i,j+1,t,0)):
                    np.testing.assert_allclose(a,b,atol=1e-12)

    def test_random_bound(self):
        rng=np.random.default_rng(5)
        for _ in range(10):
            n=rng.integers(-100,100,(5,5))
            s=make(lambda x,z:n[z,x]/100)
            self.assertLessEqual(s.control_bounds(),1e-12)

    def test_grade(self):
        s=make(lambda x,z:3+.1*(x-2)**2)
        p=profile(s,0,1.3,1,0,4)
        self.assertLess(max(p["newGradeChange"]),max(p["oldGradeChange"]))
        self.assertAlmostEqual(p["smooth"][0],p["old"][0])

    def test_mesh_diagonal(self):
        h=np.array([[0.,1.],[2.,4.]])
        self.assertAlmostEqual(float(mesh_height(h,np.array(.75),np.array(.25))),1.5)
        self.assertAlmostEqual(float(mesh_height(h,np.array(.25),np.array(.75))),2.)
        self.assertAlmostEqual(float(slope_jumps(h,1)[0]),2**.5)

    def test_missing(self):
        with self.assertRaises(ValueError):Surface.from_nodes({(0,0):1,(1,0):2,(0,1):3})

    def test_no_extrapolation(self):
        s=make(lambda x,z:0)
        with self.assertRaises(ValueError):s.evaluate(-.001,0)

if __name__=="__main__":unittest.main()
