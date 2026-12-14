import json
from pathlib import Path
import tempfile
import unittest

import numpy as np
from build_v15_regional_terrain_mesh import (
    Survey,assemble,compile_cell,decode_mesh,edge_relation,inherited_points,
    mesh_edges,raw_mesh,sha,source_plane,source_quads,verify_raw_source_seams,
    ELEV_HEADER,MISSING,
)
from verify_v15_regional_terrain_mesh import (
    certify_generated,compare,inspect_payload,perimeter,verify,
)


def tile(key,holes=()):
    z,x=np.mgrid[0:65,0:65]
    h=(2000+key[0]*64+x+2*(key[1]*64+z)).astype("<i4")
    for u,v in holes:
        h[v,u]=MISSING
    return h


def write_survey(root,tiles):
    root.mkdir()
    rows=[]
    with (root/"height.bin").open("wb") as file:
        for k,h in sorted(tiles.items()):
            raw=ELEV_HEADER.pack(b"NYCELEV1",*k,1,65)+h.tobytes()
            rows.append(dict(x=k[0],z=k[1],offset=file.tell(),length=len(raw),
                             sha256=sha(raw),source="fixture",sourceSHA256="a"*64))
            file.write(raw)
        size=file.tell()
    manifest=dict(format="NYCELEV-PACK1",verticalDatum="NAVD88",spacing=1,byteCount=size,tiles=rows)
    (root/"index.json").write_text(json.dumps(manifest))


def write_parent(root,key,h,overrides=None):
    root.mkdir()
    (v,t,_),reason=compile_cell(h,overrides or {})
    assert not reason
    raw=raw_mesh(key,v,t)
    name=f"{key[0]}_{key[1]}.adp"
    (root/name).write_bytes(raw)
    data=json.dumps(dict(verticalDatum="NAVD88",status="candidate-not-active",cells=1,
                    rows=[dict(x=key[0],z=key[1],file=name,sha256=sha(raw),bytes=len(raw),
                               vertices=len(v),triangles=len(t))])).encode()
    (root/"extension.json").write_bytes(data)
    return sha(data)


class RegionalTests(unittest.TestCase):
    def test_full_plane(self):
        h=tile((0,0))
        (v,t,bound),reason=compile_cell(h,{})
        self.assertIsNone(reason)
        self.assertEqual((len(v),len(t),bound),(4225,8192,0))
        self.assertEqual(certify_generated(v,t,h,dict(sourceQuads=4096))[1],4096)

    def test_missing_quad(self):
        h=tile((0,0),[(32,32)])
        (v,t,_),reason=compile_cell(h,{})
        self.assertIsNone(reason)
        self.assertEqual(len(t),8184)
        self.assertEqual(certify_generated(v,t,h,dict(sourceQuads=4092))[1],4092)
        self.assertFalse(np.any(np.all(v[:,[0,2]]==[32,32],axis=1)))

    def test_all_missing_quads(self):
        h=np.full((65,65),MISSING,dtype="<i4")
        h[5,5]=2
        self.assertEqual(compile_cell(h,{}),(None,"no-complete-source-quad"))

    def test_fractional_inheritance(self):
        a,b=tile((0,0)),tile((1,0))
        override={(64.,12.5):source_plane(a,64,12.5)+.04}
        (v,t,_),_=compile_cell(a,override)
        self.assertEqual(len(t),8193)
        parent={(0,0):mesh_edges(v,t)}
        inherited=inherited_points((1,0),parent)
        (vv,tt,bound),reason=compile_cell(b,inherited)
        self.assertIsNone(reason)
        self.assertLessEqual(bound,.120001)
        self.assertEqual(len(tt),8193)
        old=parent[(0,0)].segments["right"]
        new=mesh_edges(vv,tt).segments["left"]
        self.assertEqual(edge_relation(old,new),("exact",64.,0.))
        self.assertEqual(compare(perimeter(v,t)["right"],perimeter(vv,tt)["left"]),("exact",64.,0.))
        certify_generated(vv,tt,b,dict(sourceQuads=4096))

    def test_incompatible_displacement(self):
        h=tile((0,0))
        self.assertEqual(compile_cell(h,{(64.,12.5):source_plane(h,64,12.5)+.5}),
                         (None,"inherited-edge-displacement"))

    def test_inherited_nodata(self):
        h=tile((0,0),[(64,12)])
        self.assertEqual(compile_cell(h,{(64.,12.5):20.}),
                         (None,"inherited-edge-missing-source"))

    def test_independent_wrong_triangle(self):
        h=tile((0,0))
        (v,t,_),_=compile_cell(h,{})
        bad=t.copy();bad[1]=bad[0]
        with self.assertRaises(ValueError):
            certify_generated(v,bad,h,dict(sourceQuads=4096))

    def test_independent_displaced_vertex(self):
        h=tile((0,0))
        (v,t,_),_=compile_cell(h,{})
        bad=v.copy();bad[1000,1]+=.1
        with self.assertRaises(ValueError):
            certify_generated(bad,t,h,dict(sourceQuads=4096))

    def test_partial_edge(self):
        a={(0.,1.):(1.,2.)};b={(0.,1.):(1.,2.),(1.,2.):(2.,3.)}
        self.assertEqual(edge_relation(a,b),("partial",1.,1.))
        self.assertEqual(compare([(0.,1.,1.,2.)],[(0.,1.,1.,2.),(1.,2.,2.,3.)]),("partial",1.,1.))
        bad={(0.,.5):(1.,1.5),(.5,1.):(1.5,2.)}
        self.assertEqual(edge_relation(a,bad)[0],"incompatible")
        with self.assertRaises(ValueError):
            compare([(0.,1.,1.,2.)],[(0.,.5,1.,1.5),(.5,1.,1.5,2.)])

    def test_complete_package_and_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            survey,parent,out=root/"survey",root/"parent",root/"out"
            cells={(0,0),(1,0),(0,1),(1,1),(2,0)}
            heights={k:tile(k) for k in cells-{(2,0)}}
            heights[(1,1)][20,20]=MISSING
            write_survey(survey,heights)
            revision=write_parent(parent,(0,0),heights[(0,0)],
                                  {(64.,12.5):source_plane(heights[(0,0)],64,12.5)+.04})
            result=assemble(survey,parent,out,revision,{(0,0)},cells)
            self.assertEqual(result["geometryCells"],4)
            self.assertEqual(result["absent"],[[2,0]])
            receipt=verify(survey,parent,out,revision,{(0,0)},cells)
            self.assertEqual(receipt["geometryCells"],4)
            self.assertEqual(receipt["summary"]["partial"],1)
            blob=out/"mesh.bin"
            data=bytearray(blob.read_bytes());data[-1]^=1;blob.write_bytes(data)
            with self.assertRaises(ValueError):
                verify(survey,parent,out,revision,{(0,0)},cells)

    def test_source_seam_conflict(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"source"
            a,b=tile((0,0)),tile((1,0))
            b[5,0]+=1
            write_survey(p,{(0,0):a,(1,0):b})
            with Survey(p,{(0,0),(1,0)}) as s:
                with self.assertRaises(ValueError):
                    verify_raw_source_seams(s)

    def test_decode_rejects_index_escape(self):
        h=tile((0,0))
        (v,t,_),_=compile_cell(h,{})
        raw=bytearray(raw_mesh((0,0),v,t))
        raw[-4:]=b"\xff\xff\xff\xff"
        with self.assertRaises(ValueError):
            decode_mesh(raw,(0,0))
        with self.assertRaises(ValueError):
            inspect_payload(raw,(0,0))


if __name__=="__main__":
    unittest.main()
