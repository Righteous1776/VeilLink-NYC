import importlib.util
import pathlib
import unittest

path=pathlib.Path(__file__).resolve().parents[2]/"Tools/CI/analyze-v15-pickup-topology.py"
spec=importlib.util.spec_from_file_location("pickup",path)
pickup=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pickup)

class TopologyTests(unittest.TestCase):
    def test_seam_weld_and_partition(self):
        points=[(0,0,0),(1,0,0),(0,1,0),
                (1.00000001,0,0),(0,1,0),(1,1,0),
                (4,0,0),(5,0,0),(4,1,0)]
        faces=[(0,1,2),(3,4,5),(6,7,8)]
        parts=pickup.components(points,faces,1e-6)
        self.assertEqual([x["triangles"] for x in parts],[2,1])
        self.assertEqual(sorted(i for p in parts for i in p["triangleIds"]),[0,1,2])
    def test_transform(self):
        a=pickup.local({"translation":[1,2,3],"scale":[2,3,4]})
        b=pickup.local({"translation":[1,0,0]})
        self.assertEqual(pickup.transform(pickup.mul(a,b),(1,1,1)),(5,5,7))
    def test_no_false_wheel_on_body(self):
        body=pickup.bounds([(-1,0,-2),(1,1,2)])
        part={"triangles":1000,"bounds":body}
        self.assertEqual(pickup.wheel_quadrants([part],body),{})
    def test_four_islands_screen(self):
        body=pickup.bounds([(-1,0,-2),(1,1.6,2)])
        parts=[]
        for x in (-.82,.82):
            for z in (-1.2,1.2):
                b=pickup.bounds([(x-.12,.01,z-.3),(x+.12,.61,z+.3)])
                parts.append({"triangles":48,"bounds":b})
        self.assertEqual(len(pickup.wheel_quadrants(parts,body)),4)
    def test_bad_transform_rejects(self):
        with self.assertRaises(ValueError):
            pickup.local({"rotation":[0,0,0,0]})
if __name__=="__main__":
    unittest.main()
