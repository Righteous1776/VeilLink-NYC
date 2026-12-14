import unittest
from build_v15_expanded_compact import analyze,SHARED,STAGING,PRESENTATION
class CompactModel(unittest.TestCase):
    def fixture(self):
        keys={(x,z) for x in range(-5,6) for z in range(-5,5)}
        return ({k:dict(finalBytes=1024*1024,requestBytes=2*1024*1024) for k in keys},
                {k:dict(unresolvedMassingIDs=[]) for k in keys})
    def test_all(self):
        costs,rows=self.fixture()
        s=analyze(costs,rows)
        self.assertEqual((s["steadyCenters"],s["modeledDirections"],s["reachableCenters"]),(72,254,72))
        self.assertEqual(s["maximumOverlap"],13*1024*1024+SHARED+STAGING+PRESENTATION)
    def test_held(self):
        costs,rows=self.fixture();rows[5,4]["unresolvedMassingIDs"]=[1]
        s=analyze(costs,rows)
        self.assertEqual(s["eligibleSteadyCenters"],71)
        self.assertEqual(s["reachableCenters"],71)
    def test_budget(self):
        costs,rows=self.fixture()
        costs[0,0]=dict(finalBytes=20*1024*1024,requestBytes=21*1024*1024)
        s=analyze(costs,rows)
        self.assertFalse(s["spawnWithinModel"])
        self.assertEqual(s["reachableCenters"],0)
if __name__=="__main__":unittest.main()
