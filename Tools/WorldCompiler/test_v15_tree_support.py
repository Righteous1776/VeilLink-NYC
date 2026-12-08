import unittest
import numpy as np
from shapely.geometry import box
from v15_urban_sources import Spatial
from v15_street_support import SurfaceIndex
from v15_tree_support import Tree,select

def surface(y,family="sidewalk"):
    return SurfaceIndex([[(-5,y,-5),(5,y,5),(5,y,-5)],[(-5,y,-5),(-5,y,5),(5,y,5)]],[family]*2)

def tree(y=.22):
    m=np.eye(4);m[:3,3]=[0,y,0]
    v=np.zeros((8,12))
    v[:4,:3]=[[-.1,0,-.1],[.1,0,-.1],[.1,0,.1],[-.1,0,.1]]
    v[4:,:3]=[[-2,4,-2],[2,4,-2],[2,4,2],[-2,4,2]]
    v[4:,3]=1
    p=dict(matrix=m.flatten(order="F").tolist(),center=[0,y+6,0],tint=[.3,.4,.2,.1],types=[0,1,2],tier=1)
    return Tree(1,dict(x=0,y=y,z=0),p,m,v)

class TreeSupportTest(unittest.TestCase):
    def run_case(self,t=None,original=None,revised=None,blocked=None,lanes=None,street=None,prior=None):
        empty=Spatial([])
        return select(t or tree(),original or surface(.22),revised or surface(12.22),
                      blocked or empty,lanes or empty,empty,street or empty,prior or [],
                      box(-5,-5,5,5),(4,4))

    def test_root(self):
        r,shape=self.run_case()
        self.assertAlmostEqual(shape.area,.04)
        self.assertAlmostEqual(r["offsetY"],12)
        self.assertAlmostEqual(r["pose"]["matrix"][13],12.22,places=5)
        self.assertAlmostEqual(r["pose"]["center"][1],18.22,places=5)
        self.assertEqual(r["pose"]["types"],[0,1,2])
        self.assertEqual(r["pose"]["tint"],tree().pose["tint"])
        self.assertAlmostEqual(r["solid"][6]-r["solid"][5],2,places=5)

    def test_original_lane(self):
        with self.assertRaisesRegex(ValueError,"lane corridor"):
            self.run_case(lanes=Spatial([(1,box(-1,-1,1,1))]))

    def test_street_obstacle(self):
        with self.assertRaisesRegex(ValueError,"street obstacle"):
            self.run_case(street=Spatial([(1,box(-1,-1,1,1))]))

    def test_building(self):
        with self.assertRaisesRegex(ValueError,"building"):
            self.run_case(blocked=Spatial([(1,box(-1,-1,1,1))]))

    def test_wrong_family(self):
        with self.assertRaisesRegex(ValueError,"support family"):
            self.run_case(original=surface(.22,"road-surface"))

    def test_raised(self):
        with self.assertRaisesRegex(ValueError,"raised tree"):
            self.run_case(t=tree(1))

    def test_duplicate_root(self):
        with self.assertRaisesRegex(ValueError,"root overlap"):
            self.run_case(prior=[box(-1,-1,1,1)])

if __name__=="__main__":
    unittest.main()
