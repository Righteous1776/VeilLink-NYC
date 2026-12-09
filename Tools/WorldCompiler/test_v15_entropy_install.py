import unittest
import zlib
import numpy as np
from package_v15_entropy_install import (
    choose,strict_inflate,decode_choice,compact_zlib,MAX_FILE,
)
from v15_column_storage_codec import encode
from test_v15_column_storage import road,flat


class EntropyTests(unittest.TestCase):
    def test_strict_zlib(self):
        raw=b"NYC"*1000
        stored=compact_zlib(raw)
        self.assertEqual(strict_inflate(stored,len(raw)),raw)
        for bad in (stored[:-1],stored+b"\0",stored+stored,b"\0"*8):
            with self.assertRaises((ValueError,zlib.error)):strict_inflate(bad,len(raw))
    def test_wrong_output_extent(self):
        raw=b"a"*100000
        stored=compact_zlib(raw)
        for count in (0,1,len(raw)-1,len(raw)+1,MAX_FILE+1):
            with self.assertRaises(ValueError):strict_inflate(stored,count)
    def test_bad_checksum(self):
        raw=b"hello"*300
        s=bytearray(compact_zlib(raw))
        s[-1]^=1
        with self.assertRaises(zlib.error):strict_inflate(s,len(raw))
    def test_raw_fallback(self):
        mode,stored,intermediate,sizes=choose(b"a")
        self.assertEqual((mode,stored,intermediate),("raw",b"a",b"a"))
        self.assertEqual(len(stored),min(sizes.values()))
    def test_compressed(self):
        raw=bytes(100000)
        mode,stored,intermediate,sizes=choose(raw)
        self.assertEqual(mode,"zlib-raw")
        self.assertEqual(decode_choice(mode,stored,len(raw),len(intermediate))[0],raw)
    def test_candidates(self):
        for raw in (road(300,40),flat(300,100),flat(0,0,0)):
            column,_=encode(raw)
            c=column if len(column)<len(raw) else None
            mode,stored,intermediate,sizes=choose(raw,c)
            self.assertEqual(len(stored),min(sizes.values()))
            self.assertEqual(decode_choice(mode,stored,len(raw),len(intermediate))[0],raw)
    def test_bad_mode(self):
        with self.assertRaises(ValueError):decode_choice("unknown",b"x",1,1)
    def test_column_mismatch(self):
        r=road(300,40)
        column,_=encode(road(301,40))
        with self.assertRaises(ValueError):choose(r,column)
    def test_random(self):
        raw=np.random.default_rng(12).integers(0,256,100000,dtype=np.uint8).tobytes()
        mode,stored,intermediate,sizes=choose(raw)
        self.assertEqual(len(stored),min(sizes.values()))
        self.assertEqual(decode_choice(mode,stored,len(raw),len(intermediate))[0],raw)

if __name__=="__main__":unittest.main()
