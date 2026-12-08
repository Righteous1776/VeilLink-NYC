import unittest
import struct
from v15_indexed_road_pages import encode,decode,HEADER
class IndexedRoadTest(unittest.TestCase):
    def test_exact(self):
        a=struct.pack("<4f",0,2,0,0x909090)
        b=struct.pack("<4f",1,2,0,0x909090)
        c=struct.pack("<4f",1,2,1,0x909090)
        d=struct.pack("<4f",0,2,1,0x909090)
        u=struct.pack("<I2f",0xc007fc00,.5,.25)
        g=a+c+b+a+d+c
        attrs=u*6;mat=struct.pack("<HH",1,2)
        raw,n=encode(g,attrs,mat,-1,2,0)
        self.assertEqual(n,4)
        self.assertEqual(decode(raw,-1,2,0),(g,attrs,mat,4))
        with self.assertRaises(ValueError):decode(raw[:-1],-1,2,0)
        with self.assertRaises(ValueError):decode(raw,-1,3,0)
        bad=bytearray(raw);struct.pack_into("<H",bad,HEADER.size+n*28,65535)
        with self.assertRaises(ValueError):decode(bad,-1,2,0)
    def test_no_attribute_weld(self):
        g=struct.pack("<4f",1,2,3,5)*3
        u=struct.pack("<I2f",0xc007fc00,0,0)
        v=struct.pack("<I2f",0xc007fc00,1,0)
        raw,n=encode(g,u+v+u,b"\x01\x00",0,0,0)
        self.assertEqual(n,2)
        self.assertEqual(decode(raw,0,0,0)[1],u+v+u)
    def test_extent(self):
        with self.assertRaises(ValueError):encode(b"",b"",b"",0,0,0)
        with self.assertRaises(ValueError):encode(bytes(48),bytes(35),bytes(2),0,0,0)
if __name__=="__main__":unittest.main()
