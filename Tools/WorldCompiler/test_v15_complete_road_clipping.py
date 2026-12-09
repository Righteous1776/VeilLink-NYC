import unittest
import numpy as np
from shapely.geometry import box,Polygon
from v15_complete_road_clipping import Page,ATTR,clip_page,det,context_page

def page():
    g=np.array([[[0,1,0,123],[0,3,4,123],[4,7,4,123]],
                [[0,1,0,123],[4,7,4,123],[4,5,0,123]],
                [[10,16,10,123],[10,17,12,123],[12,19,12,123]]],dtype="<f4")
    a=np.zeros((3,3),dtype=ATTR)
    a["bits"]=0xc0000001
    a["u"]=g[:,:,0]*2
    a["v"]=g[:,:,2]*3
    return Page(g,a,np.zeros(3,dtype="<u2"))

class ClipTests(unittest.TestCase):
    def test_exact_untouched(self):
        p=page()
        result=clip_page(p,box(20,20,22,22))
        self.assertEqual(result.page.bytes(),p.bytes())
        self.assertEqual(result.untouched,3)
        self.assertEqual(result.removed_area,0)
    def test_cut_preserves_affine_attributes(self):
        p=page()
        r=clip_page(p,box(1,1,3,3))
        self.assertAlmostEqual(r.removed_area,4)
        self.assertAlmostEqual(r.original_area,r.retained_area+r.removed_area)
        self.assertAlmostEqual(r.quantized_area,r.retained_area)
        self.assertEqual(r.modified,2)
        g=r.page.geometry
        a=r.page.attributes
        np.testing.assert_allclose(g[:,:,1],1+g[:,:,0]+.5*g[:,:,2])
        np.testing.assert_allclose(a["u"],g[:,:,0]*2)
        np.testing.assert_allclose(a["v"],g[:,:,2]*3)
        self.assertTrue((a["bits"]==0xc0000001).all())
        self.assertTrue((det(g)<0).all())
        self.assertEqual(r.page.slice(len(r.page)-1,len(r.page)).bytes(),p.slice(2,3).bytes())
    def test_complete_mask(self):
        p=page()
        r=clip_page(p,box(-1,-1,20,20))
        self.assertEqual(len(r.page),0)
        self.assertAlmostEqual(r.removed_area,r.original_area)
    def test_hole_retains_road(self):
        p=page()
        mask=Polygon([(0,0),(4,0),(4,4),(0,4)],holes=[[(1,1),(3,1),(3,3),(1,3)]])
        r=clip_page(p,mask)
        self.assertAlmostEqual(r.removed_area,12)
        self.assertAlmostEqual(r.retained_area,6)
    def test_absent_uv_preserved(self):
        p=page()
        p.attributes["bits"]=0x40000001
        p.attributes["u"]=0
        p.attributes["v"]=0
        r=clip_page(p,box(1,1,3,3))
        self.assertTrue((r.page.attributes["u"]==0).all())
        self.assertTrue((r.page.attributes["v"]==0).all())
        self.assertTrue((r.page.attributes["bits"]==0x40000001).all())
    def test_context_lowering(self):
        v=np.array([[0,1,0],[0,1,64],[64,1,64],[64,1,0]],dtype="<f4")
        t=np.array([[0,1,2],[0,2,3]])
        p=context_page(v,t,0x667563)
        np.testing.assert_allclose(p.geometry[:,:,1],.8)
        self.assertTrue((p.geometry[:,:,3]==0x667563).all())
        self.assertTrue((p.attributes["bits"]&0x40000000!=0).all())

if __name__=="__main__":unittest.main()
