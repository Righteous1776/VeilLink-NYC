import struct
import unittest
import numpy as np
from v15_face_constant_road_pages import encode,decode,HEADER,MAGIC
from v15_indexed_road_pages import encode as indexed
from verify_v15_face_constant_roads import estimate_compact

def fixture():
    # Two upward-facing triangles share the same edge and UVs but have
    # different packed normals/colors/materials. No value is approximated.
    g=np.asarray([[[0,1,0,123],[0,2,4,123],[4,3,4,123]],
                  [[0,1,0,456],[4,3,4,456],[4,2,0,456]]],dtype="<f4")
    a=np.zeros((2,3,3),dtype="<u4")
    a[:,:,0]=np.asarray([0xc007fc00,0xc007fc01],dtype="<u4")[:,None]
    a[:,:,1]=g[:,:,0].view("<u4")
    a[:,:,2]=g[:,:,2].view("<u4")
    m=np.asarray([1,2],dtype="<u2")
    return g,a,m

class CodecTests(unittest.TestCase):
    def test_exact_face_factoring(self):
        g,a,m=fixture()
        r,n=encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
        old,k=indexed(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
        self.assertEqual(k,6)
        self.assertEqual(n,4)
        self.assertLess(len(r),len(old))
        self.assertEqual(decode(r,0,0,0).expand(),(g.tobytes(),a.tobytes(),m.tobytes()))
    def test_signed_zero_and_uv_flags(self):
        g,a,m=fixture()
        g[0,0,0]=-0.
        a[0,:,0]=0x4007fc00
        a[0,:,1:]=0
        a[0,0,1]=0x80000000
        r,_=encode(g.tobytes(),a.tobytes(),m.tobytes(),-1,4,16)
        self.assertEqual(decode(r,-1,4,16).expand(),(g.tobytes(),a.tobytes(),m.tobytes()))
    def test_expanded_cell_identity(self):
        g,a,m=fixture();words=(g.tobytes(),a.tobytes(),m.tobytes())
        for x,z in ((-5,-5),(5,4),(5,-5)):
            raw,_=encode(*words,x,z,0)
            self.assertEqual(decode(raw,x,z,0).expand(),words)
        for x,z in ((-6,0),(6,0),(0,5),(0,-6)):
            with self.assertRaises(ValueError):encode(*words,x,z,0)
    def test_nonconstant_color(self):
        g,a,m=fixture();g[0,0,3]=124
        with self.assertRaisesRegex(ValueError,"nonconstant color"):
            encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
    def test_nonconstant_normal(self):
        g,a,m=fixture();a[0,0,0]^=1
        with self.assertRaisesRegex(ValueError,"nonconstant packed normal"):
            encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
    def test_unavailable_uv(self):
        g,a,m=fixture();a[0,:,0]=0x4007fc00
        with self.assertRaisesRegex(ValueError,"UV"):
            encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
    def test_nonfinite(self):
        g,a,m=fixture();g[0,0,1]=float("nan")
        with self.assertRaisesRegex(ValueError,"finite"):
            encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
    def test_reversed_winding(self):
        g,a,m=fixture();g[0,[1,2]]=g[0,[2,1]];a[0,[1,2]]=a[0,[2,1]]
        with self.assertRaisesRegex(ValueError,"winding"):
            encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
    def test_payload_corruption(self):
        g,a,m=fixture();raw,k=encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
        with self.assertRaises(ValueError):decode(raw[:-1],0,0,0)
        with self.assertRaises(ValueError):decode(raw,1,0,0)
        with self.assertRaises(ValueError):decode(raw,0,0,1)
        q=bytearray(raw);struct.pack_into("<H",q,HEADER.size+k*20,k)
        with self.assertRaisesRegex(ValueError,"references"):decode(bytes(q),0,0,0)
        q=bytearray(raw);q[HEADER.size+20:HEADER.size+40]=q[HEADER.size:HEADER.size+20]
        with self.assertRaisesRegex(ValueError,"duplicate"):decode(bytes(q),0,0,0)
    def test_face_record_span(self):
        g,a,m=fixture();raw,k=encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
        q=decode(raw,0,0,0)
        self.assertEqual(q.faces.nbytes,16)
        self.assertEqual(q.indices.nbytes,12)
        self.assertEqual(q.vertices.nbytes,80)
        self.assertEqual(q.payload_bytes,len(raw)-HEADER.size)
    def test_single_face_no_omission(self):
        g,a,m=fixture();g=g[:1];a=a[:1];m=m[:1]
        raw,k=encode(g.tobytes(),a.tobytes(),m.tobytes(),0,0,0)
        self.assertEqual(k,3)
        self.assertEqual(decode(raw,0,0,0).triangle_count,1)
    def test_compact_model(self):
        row=dict(contextTriangles=100,foundationTriangles=10,contactBytes=3600,
                 contextBytes=4820,foundationBytes=516,groundBoxes=2,airBoxes=3)
        p=[dict(vertices=200,triangles=100,bytes=32+4000+1600)]
        a=estimate_compact(row,p,2000,4096,64)
        self.assertEqual(a["finalBytes"],a["gpuBufferModel"]+2000)
        self.assertGreaterEqual(a["requestBytes"],a["finalBytes"])
        self.assertGreater(estimate_compact(row,p,2000,65536,128)["requestBytes"],a["requestBytes"])

if __name__=="__main__":unittest.main()
