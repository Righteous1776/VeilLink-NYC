import struct
import unittest
import numpy as np
from v15_column_storage_codec import (
    MAGIC,HEADER,SECTION,BLOCK,RAW,CONST,FOR,XOR,DELTA,PALETTE,RUN,
    BLOCK_WORDS,encode,decode,encode_block,decode_block,pack_bits,unpack_bits,layout,
)


def road(n=300,k=40):
    header=struct.pack("<8sii4I",b"NYCFC001",-2,3,0,n,k,0)
    vertices=np.zeros((k,5),dtype="<u4")
    vertices[:,0]=np.arange(k,dtype="<u4")+0x41000000
    vertices[:,1]=0x80000000
    vertices[:,2]=np.arange(k,dtype="<u4")*127
    vertices[:,3]=np.arange(k,dtype="<u4")%4
    vertices[:,4]=0x3f800000
    indices=np.arange(n*3,dtype="<u2")%k
    faces=np.zeros((n,2),dtype="<u4")
    faces[:,0]=123
    faces[:,1]=0x40000000+(np.arange(n,dtype="<u4")//10)%5
    materials=np.arange(n,dtype="<u2")%3
    return header+vertices.tobytes()+indices.tobytes()+faces.tobytes()+materials.tobytes()


def flat(n=200,k=100,mode=2):
    if mode==0:k=n*3
    header=struct.pack("<8sii4I",b"NYCFLAT1",0,0,1,mode,n,k)
    v=np.arange(k*4,dtype="<u4").reshape(k,4)
    v[:,3]=0x667563
    idx=np.arange(n*3,dtype="<u2" if mode==2 else "<u4")%max(k,1)
    return header+v.tobytes()+(idx.tobytes() if mode else b"")


class ColumnTests(unittest.TestCase):
    def roundtrip(self,values,width,mode=None):
        a=np.array(values,dtype="<u2" if width==2 else "<u4")
        data,selected=encode_block(a,width)
        m,b,n,size=BLOCK.unpack_from(data)
        self.assertEqual(m,selected)
        self.assertEqual(n,len(a))
        self.assertEqual(size,len(data)-BLOCK.size)
        self.assertEqual(decode_block(data[BLOCK.size:],m,b,n,width).tobytes(),a.tobytes())
        if mode is not None:self.assertEqual(mode,m)
        return selected

    def test_constant(self):
        self.roundtrip([0x80000000]*100,4,CONST)

    def test_frame_of_reference(self):
        self.roundtrip([0xffff0000+(i*17)%31 for i in range(1024)],4,FOR)

    def test_palette(self):
        self.roundtrip([1,0x80000000,0xffffffff]*300,4,PALETTE)

    def test_runs(self):
        self.roundtrip([5]*400+[0xffffffff]*400+[7]*224,4,RUN)

    def test_delta_wrap(self):
        self.roundtrip([(0xfffffff0+i)&0xffffffff for i in range(1024)],4,DELTA)

    def test_xor_high_bit(self):
        self.roundtrip([0x80000000^i for i in range(1024)],4)
        # Direct predictive stream independent of encoder's chosen mode.
        values=np.array([1,3,2],dtype=np.uint64)
        payload=struct.pack("<I",0x80000000)+pack_bits(values,2)
        decoded=decode_block(payload,XOR,2,4,4)
        self.assertEqual(decoded.tolist(),[0x80000000,0x80000001,0x80000002,0x80000000])

    def test_random(self):
        r=np.random.default_rng(200)
        for width in (2,4):
            for count in (1,2,17,255,1024):
                a=r.integers(0,1<<(8*width),count,dtype=np.uint64)
                self.roundtrip(a,width)

    def test_bit_widths(self):
        for bits in range(33):
            v=np.array([0,(1<<bits)-1,0],dtype=np.uint64)
            raw=pack_bits(v,bits)
            self.assertEqual(unpack_bits(raw,len(v),bits).tolist(),v.tolist())

    def test_nonzero_padding(self):
        with self.assertRaises(ValueError):unpack_bits(b"\xff",1,1)

    def test_for_overflow(self):
        with self.assertRaises(ValueError):
            decode_block(b"\xff\xff\x02",FOR,2,8,2)

    def test_bad_palette(self):
        for data in (b"\x02\x00\x01\x00\x01\x00\x55",b"\x02\x00\x01\x00\x02\x00\x00"):
            with self.assertRaises(ValueError):decode_block(data,PALETTE,1,8,2)

    def test_bad_runs(self):
        for data in (b"\x00\x00\x01\x00",b"\xff\xff\x01\x00",
                     b"\x02\x00\x01\x00\x02\x00\x01\x00"):
            with self.assertRaises(ValueError):decode_block(data,RUN,0,20,2)

    def test_road_full(self):
        raw=road()
        encoded,_=encode(raw)
        self.assertEqual(decode(encoded),raw)
        self.assertLess(len(encoded),len(raw))

    def test_flat_full(self):
        for raw in (flat(),flat(mode=0),flat(n=0,mode=0),flat(n=30000,k=66000,mode=4)):
            encoded,_=encode(raw)
            self.assertEqual(decode(encoded),raw)

    def test_invalid_envelope(self):
        encoded,_=encode(road())
        for raw in (encoded[:-1],encoded+b"\x00",encoded[:72]):
            with self.assertRaises(ValueError):decode(raw)
        for offset in (8,12,16,20,24,28,32,36):
            raw=bytearray(encoded)
            struct.pack_into("<I",raw,offset,0xffffffff)
            with self.assertRaises(ValueError):decode(raw)

    def test_section_corruption(self):
        encoded,_=encode(road())
        for offset in (72,76,80,84):
            raw=bytearray(encoded)
            struct.pack_into("<I",raw,offset,0xffffffff)
            with self.assertRaises(ValueError):decode(raw)

    def test_invalid_source(self):
        with self.assertRaises(ValueError):encode(road()[:-1])
        with self.assertRaises(ValueError):encode(b"")
        with self.assertRaises(ValueError):encode(b"badmagic"+road()[8:])


if __name__=="__main__":
    unittest.main()
