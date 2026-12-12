import unittest
from copy import deepcopy
from build_v15_primary_lamps import is_pedestrian,source_index,matches,replay
from v15_urban_sources import f32

class LampTests(unittest.TestCase):
    def setUp(self):
        self.site=dict(x=10.2,y=4.02,z=5.3,tx=10.2,tz=5.3,color=0xffe0aa,
                       intensity=30,range=14.5,spot=False)
        mat=[1,0,0,0,0,1,0,0,0,0,1,0,10.2,12.18,5.3,1]
        self.row=dict(id=90,status="admitted",kind="lamp",x=10.2,z=5.3,
                      offsetY=12,plane=None,edits=[dict(matrix=mat),dict(matrix=mat)])
    def test_valid(self):
        self.assertEqual(matches(self.row,source_index([self.site])),[(0,self.site)])
        self.assertEqual(replay(self.row,0,self.site)["y"],f32(16.02))
    def test_held(self):
        with self.assertRaises(ValueError):replay(dict(self.row,status="review"),0,self.site)
    def test_ambiguous(self):
        self.assertEqual(len(matches(self.row,source_index([self.site,self.site]))),2)
    def test_other_light_types(self):
        for patch in [dict(spot=True),dict(store=True),dict(y=6.18),dict(color=0x48ff80)]:
            self.assertFalse(is_pedestrian(dict(self.site,**patch)))
    def test_horizontal(self):
        self.assertEqual(matches(dict(self.row,x=10.4),source_index([self.site])),[])
        with self.assertRaises(ValueError):replay(dict(self.row,x=10.4),0,self.site)
    def test_height(self):
        with self.assertRaises(ValueError):replay(dict(self.row,offsetY=13),0,self.site)
    def test_invalid_source(self):
        with self.assertRaises(ValueError):source_index([dict(self.site,x=float("nan"))])
    def test_cross_variant(self):
        s=dict(self.site,intensity=28,range=14.0)
        self.assertTrue(is_pedestrian(s))
        self.assertEqual(replay(self.row,1,s)["range"],14.0)
if __name__=="__main__":unittest.main()
