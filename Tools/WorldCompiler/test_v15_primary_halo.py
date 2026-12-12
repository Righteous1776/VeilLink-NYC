import unittest
from audit_v15_primary_halo import DOMAIN,CENTERS,LIMIT,halo,neighbors,plan,audit

class HaloAuditTests(unittest.TestCase):
    def fixture(self,held=()):
        cells=[dict(x=x,z=z,blockers=["unresolved-massing"] if (x,z) in held else [])
               for x,z in sorted(DOMAIN)]
        base=[dict(x=x,z=z,finalBytes=1000000,requestBytes=2000000) for x,z in sorted(DOMAIN)]
        marks=[dict(x=x,z=z,bytes=24,triangles=0,fragments=0) for x,z in sorted(DOMAIN)]
        street=[dict(x=x,z=z,bytes=32,triangles=0,instances=0,solids=0) for x,z in sorted(DOMAIN)]
        trees=[dict(x=x,z=z,poses=[],solids=[]) for x,z in sorted(DOMAIN)]
        return (dict(cells=cells),dict(scenarios=[dict(alignmentBytes=65536,keyAllowanceBytes=128,cells=base)]),
                dict(paintCells=marks),dict(cells=street),dict(cells=trees))
    def test_full_domain(self):
        m=audit(*self.fixture())
        self.assertEqual(m["modeledReachableCenters"],49)
        self.assertEqual(m["directedEdges"],{"modeled-overlap":312})
    def test_ownership_excludes_halo(self):
        m=audit(*self.fixture([(0,-2)]))
        self.assertEqual(m["southFromSpawn"]["status"],"ownership")
        self.assertLess(m["ownershipQualifiedCenters"],49)
        self.assertNotIn([0,-1],m["reachable"])
    def test_budget_excludes_overlap(self):
        fixture=self.fixture()
        for c in fixture[1]["scenarios"][0]["cells"]:
            c.update(finalBytes=12000000,requestBytes=16000000)
        m=audit(*fixture)
        self.assertEqual(m["modeledReachableCenters"],1)
        self.assertEqual(m["directedEdges"],{"budget":312})
    def test_neighbor_shapes(self):
        self.assertEqual(len(halo((0,0))),9)
        self.assertEqual(sum(len(neighbors(k)) for k in CENTERS),312)
    def test_order(self):
        c={k:(1,2) for k in DOMAIN}
        c[(0,-2)]=(1,100)
        peak,order=plan((0,0),(0,-1),c)
        self.assertEqual(order[0],(0,-2))
        self.assertLess(peak,LIMIT)
if __name__=="__main__":unittest.main()
