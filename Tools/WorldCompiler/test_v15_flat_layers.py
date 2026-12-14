import struct
import unittest
import numpy as np
from v15_flat_layer_codec import (
    MAGIC,HEADER,CONTEXT,FOUNDATION,RAW,INDEX16,INDEX32,encode,decode,
)


def fixture(n=3):
    q=np.array([[0.,-0.,0.,123.],[0.,0.,1.,123.],[1.,1.,1.,123.]],dtype="<f4")
    return np.tile(q,(n,1)).tobytes()


class FlatLayerTests(unittest.TestCase):
    def test_exact_dedup(self):
        source=fixture(20)
        raw=encode(source,0,0,CONTEXT)
        row=decode(raw,0,0,CONTEXT)
        self.assertEqual(row.mode,INDEX16)
        self.assertEqual(row.vertex_count,3)
        self.assertEqual(row.expand(),source)
        self.assertEqual(row.indices.tolist(),[0,1,2]*20)
        self.assertLess(row.render_bytes,len(source))
    def test_color_is_identity(self):
        q=np.frombuffer(fixture(20),dtype="<f4").copy().reshape(-1,3,4)
        q[10:,:,3]=124
        row=decode(encode(q.tobytes(),0,0,CONTEXT),0,0,CONTEXT)
        self.assertEqual(row.vertex_count,6)
        self.assertEqual(row.expand(),q.tobytes())
    def test_signed_zero_is_identity(self):
        q=np.frombuffer(fixture(20),dtype="<f4").copy().reshape(-1,3,4)
        q[10:,0,1]=0.
        row=decode(encode(q.tobytes(),0,0,CONTEXT),0,0,CONTEXT)
        self.assertEqual(row.vertex_count,4)
        self.assertEqual(row.expand(),q.tobytes())
    def test_raw_fallback(self):
        raw=encode(fixture(1),0,0,CONTEXT)
        row=decode(raw,0,0,CONTEXT)
        self.assertEqual(row.mode,RAW)
        self.assertEqual(row.expand(),fixture(1))
    def test_empty_foundation(self):
        row=decode(encode(b"",-4,4,FOUNDATION),-4,4,FOUNDATION)
        self.assertEqual(row.triangles,0)
        self.assertEqual(row.expand(),b"")
    def test_expanded_cell_identity(self):
        for x,z in ((-5,-5),(5,4),(5,-5)):
            self.assertEqual(decode(encode(fixture(),x,z,CONTEXT),x,z,CONTEXT).expand(),fixture())
        for x,z in ((-6,0),(6,0),(0,5),(0,-6)):
            with self.assertRaises(ValueError):encode(fixture(),x,z,CONTEXT)
    def test_vertical_foundation(self):
        q=np.array([[0,0,0,5],[0,1,0,5],[0,1,1,5]],dtype="<f4").tobytes()
        row=decode(encode(q,1,-1,FOUNDATION),1,-1,FOUNDATION)
        self.assertEqual(row.expand(),q)
        with self.assertRaises(ValueError):encode(q,1,-1,CONTEXT)
    def test_bad_bounds(self):
        q=np.frombuffer(fixture(),dtype="<f4").copy().reshape(-1,3,4)
        q[0,0,0]=65
        with self.assertRaises(ValueError):encode(q.tobytes(),0,0,CONTEXT)
    def test_nonfinite(self):
        q=np.frombuffer(fixture(),dtype="<f4").copy()
        q[1]=np.nan
        with self.assertRaises(ValueError):encode(q.tobytes(),0,0,CONTEXT)
    def test_face_color_mismatch(self):
        q=np.frombuffer(fixture(),dtype="<f4").copy()
        q[3]=124
        with self.assertRaises(ValueError):encode(q.tobytes(),0,0,CONTEXT)
    def test_degenerate(self):
        q=np.zeros((3,4),dtype="<f4")
        with self.assertRaises(ValueError):encode(q.tobytes(),0,0,FOUNDATION)
    def test_wrong_header(self):
        raw=encode(fixture(),0,0,CONTEXT)
        for key in ((1,0,CONTEXT),(0,1,CONTEXT),(0,0,FOUNDATION)):
            with self.assertRaises(ValueError):decode(raw,*key)
        with self.assertRaises(ValueError):decode(raw[:-1],0,0,CONTEXT)
        with self.assertRaises(ValueError):decode(raw+b"x",0,0,CONTEXT)
    def test_bad_index(self):
        raw=bytearray(encode(fixture(20),0,0,CONTEXT))
        struct.pack_into("<H",raw,HEADER.size+48,3)
        with self.assertRaises(ValueError):decode(raw,0,0,CONTEXT)
    def test_noncanonical_first_use(self):
        raw=bytearray(encode(fixture(20),0,0,CONTEXT))
        struct.pack_into("<HH",raw,HEADER.size+48,1,0)
        with self.assertRaises(ValueError):decode(raw,0,0,CONTEXT)
    def test_large_index(self):
        # 66,000 distinct vertices, repeated twice with no geometry loss.
        count=22000
        i=np.arange(count,dtype=np.float32)
        q=np.empty((count,3,4),dtype="<f4")
        q[:,:,0]=np.array([0,0,1])
        q[:,:,2]=np.array([0,1,1])
        q[:,:,1]=i[:,None]/100
        q[:,:,3]=123
        source=np.concatenate([q,q]).tobytes()
        layer=decode(encode(source,0,0,CONTEXT),0,0,CONTEXT)
        self.assertEqual(layer.vertex_count,66000)
        self.assertEqual(layer.mode,INDEX32)
        self.assertEqual(layer.expand(),source)


if __name__=="__main__":
    unittest.main()
