import unittest
import struct
from v15_urban_sources import Mass,f32
from build_v15_source_massing import translate,validate_box

def raw(material=3,faces=0o4321):
    return struct.pack("<II8fIf",1,material,10,15,20,8,30,6,.2,.5,faces,42.5)

class SourceMassingTest(unittest.TestCase):
    def test_translation(self):
        a=raw()
        b=translate(a,13.24)
        self.assertEqual(a[:12],b[:12])
        self.assertEqual(a[16:],b[16:])
        self.assertEqual(Mass.decode(b).y,f32(15+13.24))

    def test_road_rejected(self):
        with self.assertRaises(ValueError):translate(raw(material=6),1)

    def test_invalid_facade(self):
        with self.assertRaises(ValueError):translate(raw(faces=7),1)

    def test_nonfinite_offset(self):
        with self.assertRaises(ValueError):translate(raw(),float("nan"))

    def test_collision(self):
        m=Mass.decode(raw())
        b=(m.x,m.z,m.width/2,m.depth/2,m.yaw,f32(m.base+13.24),f32(m.top+13.24))
        self.assertLessEqual(validate_box(m,b,13.24),.0001)
        with self.assertRaises(ValueError):validate_box(m,(*b[:6],b[6]+1),13.24)

    def test_foundation_envelope(self):
        m=Mass.decode(raw())
        offset=13.24
        b=(m.x,m.z,m.width/2,m.depth/2,m.yaw,f32(7-.2),f32(m.top+offset))
        self.assertLessEqual(validate_box(m,b,offset,7),.0001)
        with self.assertRaises(ValueError):validate_box(m,b,offset)
        with self.assertRaises(ValueError):validate_box(m,b,offset,8)
        with self.assertRaises(ValueError):validate_box(m,(*b[:6],b[6]+1),offset,7)

if __name__=="__main__":
    unittest.main()
