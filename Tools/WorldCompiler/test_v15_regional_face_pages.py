import json
from pathlib import Path
import struct
import tempfile
import unittest

import numpy as np

from v15_face_constant_road_pages import encode,decode
from package_v15_regional_face_pages import build,sha,TERRAIN_PIN,canonical
from verify_v15_regional_face_pages import verify,unpack


def fixture():
    g=np.array([[[0,1,0,123],[0,2,4,123],[4,3,4,123]],
                [[0,1,0,456],[4,3,4,456],[4,2,0,456]]],dtype="<f4")
    a=np.zeros((2,3,3),dtype="<u4")
    a[:,:,0]=np.array([0xc007fc00,0xc007fc01],dtype="<u4")[:,None]
    a[:,:,1]=g[:,:,0].view("<u4");a[:,:,2]=g[:,:,2].view("<u4")
    g[0,0,0]=-0.
    m=np.array([0,1],dtype="<u2")
    return g,a,m


def source(root):
    root.mkdir()
    g,a,m=fixture()
    key=(10,10)
    stem="10_10_p0"
    xyz=g[:,:,:3].copy();xyz[:,:,0]+=640;xyz[:,:,2]+=640
    (root/(stem+".metal")).write_bytes(g.tobytes())
    (root/(stem+".uvn")).write_bytes(a.tobytes())
    (root/(stem+".mat")).write_bytes(m.tobytes())
    rows=[]
    for x in range(24):
        for z in range(24):
            r=dict(x=x,z=z,sourceMeshSHA256=None,sourceCellSHA256=None)
            if (x,z)==key:
                r.update(status="classified-candidate",sourceMeshSHA256="a"*64,
                         sourceCellSHA256="b"*64,triangles=2,contactTriangles=1,
                         sourceTriangles=2,geometrySHA256=sha(xyz.tobytes()),
                         pages=[dict(page=0,firstTriangle=0,triangles=2,stem=stem,
                                    geometrySHA256=sha(g.tobytes()),attributeSHA256=sha(a.tobytes()),
                                    materialSHA256=sha(m.tobytes()))])
            else:
                r.update(status="review",reason="terrain-unavailable")
            rows.append(r)
    mat=[dict(family="road-surface",legacyRGB=123),dict(family="curb",legacyRGB=456)]
    (root/"materials.json").write_bytes(canonical(mat))
    manifest=dict(schema="nyc-v15-regional-classified-roads.v1",status="candidate-not-active",
        sector="se",sourceTerrainSHA256=TERRAIN_PIN,runtimeQualifiedCells=[],cellMeters=64,
        coordinateStep=8192,admittedCells=1,triangles=2,selectedSourceFragments=2,reviewCells=575,cells=rows)
    raw=canonical(manifest);pin=sha(raw)
    (root/"regional-roads.json").write_bytes(raw)
    proof=dict(schema="nyc-v15-regional-road-verification.v1",status="classified-candidate-verified",
        sector="se",sourceRoadSHA256=pin,sourceTerrainSHA256=TERRAIN_PIN,runtimeQualifiedCells=[],
        totals=dict(admitted=1,triangles=2,contact=1,source=2,review=575))
    (root/"verification.json").write_bytes(canonical(proof))
    return pin,(1,2,1,2)


class Tests(unittest.TestCase):
    def test_region_explicit(self):
        g,a,m=fixture()
        words=(g.tobytes(),a.tobytes(),m.tobytes())
        for x,z in ((-24,-24),(23,23),(17,-12)):
            with self.assertRaises(ValueError):
                encode(*words,x,z,0)
            packed,k=encode(*words,x,z,0,regional=True)
            self.assertEqual(decode(packed,x,z,0,regional=True).expand(),words)
            self.assertEqual(unpack(packed,(x,z),dict(page=0,triangles=2,vertices=k)),words)
        for x,z in ((24,0),(-25,0),(0,24)):
            with self.assertRaises(ValueError):
                encode(*words,x,z,0,regional=True)

    def test_corrupt_indices(self):
        g,a,m=fixture()
        raw,k=encode(g.tobytes(),a.tobytes(),m.tobytes(),10,10,0,regional=True)
        bad=bytearray(raw);struct.pack_into("<H",bad,32+k*20,k)
        with self.assertRaises(ValueError):
            unpack(bad,(10,10),dict(page=0,triangles=2,vertices=k))

    def test_full_sector_and_tamper(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);src=root/"source";out=root/"out"
            pin,totals=source(src)
            m=build(src,out,"se",pin,totals)
            r=verify(src,out,"se",pin=pin,expected=totals)
            self.assertEqual(r["totals"],m["totals"])
            self.assertEqual(r["totals"]["triangles"],2)
            self.assertEqual(r["totals"]["reviewCells"],575)
            path=out/"pages.bin"
            data=bytearray(path.read_bytes());data[-1]^=1;path.write_bytes(data)
            with self.assertRaises(ValueError):
                verify(src,out,"se",pin=pin,expected=totals)

    def test_source_manifest_mismatch(self):
        with tempfile.TemporaryDirectory() as tmp:
            src=Path(tmp)/"source";pin,totals=source(src)
            with self.assertRaises(ValueError):
                build(src,Path(tmp)/"out","se","f"*64,totals)

    def test_source_page_corruption(self):
        with tempfile.TemporaryDirectory() as tmp:
            src=Path(tmp)/"source";pin,totals=source(src)
            p=src/"10_10_p0.uvn"
            raw=bytearray(p.read_bytes());raw[0]^=1;p.write_bytes(raw)
            with self.assertRaises(ValueError):
                build(src,Path(tmp)/"out","se",pin,totals)


if __name__=="__main__":
    unittest.main()
