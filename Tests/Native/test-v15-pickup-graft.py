import importlib.util
from pathlib import Path
import unittest

path=Path(__file__).resolve().parents[2]/"Tools/CI/graft-v15-pickup-wheels.py"
spec=importlib.util.spec_from_file_location("graft",path)
g=importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

class GraftTests(unittest.TestCase):
    def test_exact_face_partition_and_boundary_preservation(self):
        points=[(1,.4,1.7),(1,.5,1.7),(1,.4,1.8),(0,1,0),(0,1,1)]
        keep,cut,edge=g.partition(points,[(0,1,2),(0,1,3),(2,3,4)],
                                  {"FL":(1,.4,1.7)},.5,.3)
        self.assertEqual(cut["FL"],[0])
        self.assertEqual(keep,[(0,1,3),(2,3,4)])
        self.assertEqual(edge["FL"],2)

    def test_profile_hubs(self):
        hubs=g.wheel_centers({"halfTrack":.91,"halfWheelbase":1.73,"wheelRadius":.42})
        self.assertEqual(hubs["wheel_FL"],(.91,.42,1.73))
        self.assertEqual(hubs["wheel_RR"],(-.91,.42,-1.73))

    def test_affine_inverse(self):
        m=[0,0,-2,0,0,3,0,0,4,0,0,0,3,5,7,1]
        product=g.mul(m,g.affine_inverse(m))
        for a,b in zip(product,g.top.identity()):
            self.assertAlmostEqual(a,b)
        with self.assertRaises(ValueError):
            g.affine_inverse([0]*16)

    def test_material_index_offsets(self):
        body={"images":[{}],"textures":[{}],"samplers":[{}],"materials":[{}]}
        donor={"images":[{}],"textures":[{"sampler":0,"extensions":{"KHR_texture_basisu":{"source":0}}}],
               "samplers":[{}],"materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}]}
        merged,offset=g.merge_materials(body,donor)
        self.assertEqual(offset,1)
        self.assertEqual(merged["materials"][1]["pbrMetallicRoughness"]["baseColorTexture"]["index"],1)
        self.assertEqual(merged["textures"][1]["extensions"]["KHR_texture_basisu"]["source"],1)
        self.assertEqual(donor["textures"][0]["sampler"],0)

    def test_compacted_indexed_primitive(self):
        import struct
        data=struct.pack("<12f",0,0,0,1,0,0,0,1,0,10,10,10)
        source={"streams":[{"format":"float32","components":3,"count":4,"offset":0}]}
        b=g.Builder({"materials":[],"images":[],"textures":[],"samplers":[]})
        p=b.primitive(source,data,{"attributes":{"POSITION":0},"vertexCount":4},[(0,1,2)],0)
        self.assertEqual(p["vertexCount"],3)
        self.assertEqual(p["triangles"],1)
        self.assertEqual(len(b.geo),48)
        self.assertEqual(struct.unpack("<3I",b.geo[-12:]),(0,1,2))

if __name__=="__main__":
    unittest.main()
