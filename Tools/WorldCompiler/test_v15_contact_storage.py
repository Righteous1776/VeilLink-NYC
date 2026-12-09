import struct
import unittest
import numpy as np

from v15_contact_storage_codec import (
    HEADER,BLOCK,BLOCK_TRIANGLES,RAW,INDEX16,DELTA,encode,decode,choose_block,
    Varints,put_varint,decode_indices,decode_vertices,validate_dictionary,
)


def fixture(count=20,x=0,z=0):
    v=np.array([[64*x,-0.,64*z],[64*x,1.,64*z+1],[64*x+1,2.,64*z+1]],dtype="<f4")
    return np.tile(v,(count,1)).tobytes()


class ContactStorageTests(unittest.TestCase):
    def test_repeated(self):
        raw=fixture(200)
        packed=encode(raw,0,0)
        expanded,blocks=decode(packed,0,0)
        self.assertEqual(expanded,raw)
        self.assertEqual(blocks[0].vertices,3)
        self.assertIn(blocks[0].mode,(INDEX16,DELTA))
        self.assertLess(len(packed),len(raw))

    def test_world_coords(self):
        for x,z in ((-4,-4),(-1,4),(4,-1),(4,4)):
            raw=fixture(100,x,z)
            self.assertEqual(decode(encode(raw,x,z),x,z)[0],raw)

    def test_block_reset(self):
        raw=fixture(BLOCK_TRIANGLES*2+1)
        out,blocks=decode(encode(raw,0,0),0,0)
        self.assertEqual(out,raw)
        self.assertEqual([b.triangles for b in blocks],[BLOCK_TRIANGLES,BLOCK_TRIANGLES,1])

    def test_signed_zero(self):
        q=np.frombuffer(fixture(200),dtype="<f4").copy().reshape(-1,3,3)
        q[100:,0,1]=0.
        raw=q.tobytes()
        expanded,blocks=decode(encode(raw,0,0),0,0)
        self.assertEqual(expanded,raw)
        self.assertEqual(blocks[0].vertices,4)

    def test_raw_single_face(self):
        raw=fixture(1)
        info,_,_=choose_block(raw)
        self.assertLessEqual(info.payload_bytes,len(raw))
        from v15_contact_storage_codec import MAGIC
        packed=HEADER.pack(MAGIC,0,0,1,1,BLOCK_TRIANGLES,0)+BLOCK.pack(1,3,RAW,36,0,0)+raw
        decoded,blocks=decode(packed,0,0)
        self.assertEqual(decoded,raw)
        self.assertEqual(blocks[0].mode,RAW)

    def test_varint_bounds(self):
        values=[0,1,127,128,16383,16384,0xffffffff]
        data=bytearray()
        for x in values:put_varint(data,x)
        r=Varints(data)
        self.assertEqual([r.get() for _ in values],values)
        r.end()
        for bad in (b"\x80",b"\x80\x00",b"\xff\xff\xff\xff\x10",b"\x80"*6):
            with self.assertRaises(ValueError):Varints(bad).get()

    def test_varint_trailing(self):
        with self.assertRaises(ValueError):decode_vertices(b"\0\0\0\0",1)

    def test_index_delta_range(self):
        with self.assertRaises(ValueError):decode_indices(b"\x01",1,1)
        with self.assertRaises(ValueError):decode_indices(b"\x02",1,1)

    def test_canonical_dictionary(self):
        v=np.array([[1,2,3],[4,5,6]],dtype="<u4")
        for indices in ([1,0,1],[0,0,0],[0,2,1]):
            with self.assertRaises(ValueError):
                validate_dictionary(v,np.array(indices,dtype="<u2"))
        with self.assertRaises(ValueError):
            validate_dictionary(np.array([[1,2,3],[1,2,3]],dtype="<u4"),np.array([0,1,0],dtype="<u2"))

    def test_extent(self):
        packed=encode(fixture(200),0,0)
        for bad in (packed[:-1],packed+b"\0",packed[:HEADER.size]):
            with self.assertRaises(ValueError):decode(bad,0,0)
        with self.assertRaises(ValueError):decode(packed,1,0)
        with self.assertRaises(ValueError):encode(b"",0,0)

    def test_block_header_corruption(self):
        raw=encode(fixture(100),0,0)
        for offset,value in ((0,0),(4,0),(8,9),(12,0xffffffff),(16,0xffffffff),(20,1)):
            damaged=bytearray(raw)
            struct.pack_into("<I",damaged,HEADER.size+offset,value)
            with self.assertRaises(ValueError):decode(damaged,0,0)

    def test_invalid_coordinates(self):
        q=np.frombuffer(fixture(1),dtype="<f4").copy()
        for value in (np.nan,np.inf,65.):
            q[0]=value
            with self.assertRaises(ValueError):encode(q.tobytes(),0,0)

    def test_wrong_winding(self):
        v=np.frombuffer(fixture(1),dtype="<f4").reshape(3,3)
        with self.assertRaises(ValueError):encode(v[::-1].tobytes(),0,0)

    def test_degenerate(self):
        with self.assertRaises(ValueError):encode(bytes(36),0,0)

    def test_irregular_mesh(self):
        rng=np.random.default_rng(42)
        n=2000
        q=np.empty((n,3,3),dtype="<f4")
        x,z=rng.uniform(0,60,(2,n))
        q[:,:,0]=x[:,None]+np.array([0,0,1])
        q[:,:,2]=z[:,None]+np.array([0,1,1])
        q[:,:,1]=rng.uniform(-20,50,(n,3))
        raw=q.tobytes()
        self.assertEqual(decode(encode(raw,0,0),0,0)[0],raw)


if __name__=="__main__":
    unittest.main()
