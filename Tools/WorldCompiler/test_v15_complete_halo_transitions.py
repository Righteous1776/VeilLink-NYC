import unittest
from itertools import permutations
from audit_v15_complete_halo_transitions import (
    CELLS,CENTERS,CARDINAL,DIAGONAL,halo,pairs,optimal_load,transition,
    connected_components,summarize_edges,validate_scenario
)
from compile_v15_complete_urban import HALO_BUDGET,REQUEST_BUDGET

M=1024*1024


def uniform(final=8*M,request=12*M):
    cells={k:dict(finalBytes=final,requestBytes=request) for k in CELLS}
    halos={k:dict(status="within-model") for k in CENTERS}
    return cells,halos


class TransitionTests(unittest.TestCase):
    def test_grid_coverage(self):
        self.assertEqual(len(list(pairs(CARDINAL))),168)
        self.assertEqual(len(list(pairs(DIAGONAL))),144)
        for center in CENTERS:
            self.assertEqual(len(halo(center)),9)
            self.assertTrue(halo(center)<=CELLS)

    def test_optimal_load_all_permutations(self):
        c={(0,0):dict(finalBytes=4,requestBytes=12),
           (0,1):dict(finalBytes=8,requestBytes=9),
           (1,0):dict(finalBytes=5,requestBytes=13),
           (1,1):dict(finalBytes=3,requestBytes=7)}
        final,peak,order=optimal_load(set(c),c,20)
        self.assertEqual(final,40)
        brute=[]
        for seq in permutations(c):
            resident=20
            high=resident
            for k in seq:
                high=max(high,resident+c[k]["requestBytes"])
                resident+=c[k]["finalBytes"]
            brute.append(high)
        self.assertEqual(peak,min(brute))
        self.assertEqual(set(order),set(c))

    def test_cardinal_overlap(self):
        c,h=uniform()
        r=transition((0,0),(1,0),c,h)
        self.assertEqual((r["retainedCells"],r["retiredCells"],r["newCells"]),(6,3,3))
        self.assertEqual(r["fenceFirstPeakBytes"],76*M)
        self.assertEqual(r["overlapPeakBytes"],100*M)
        self.assertEqual(r["classification"],"overlap-within-model")

    def test_diagonal_overlap(self):
        c,h=uniform()
        r=transition((0,0),(1,1),c,h)
        self.assertEqual((r["retainedCells"],r["retiredCells"],r["newCells"]),(4,5,5))
        self.assertEqual(r["unionBytes"],112*M)

    def test_fence_required(self):
        c,h=uniform(12*M,16*M)
        r=transition((0,0),(1,0),c,h)
        self.assertEqual(r["fenceFirstPeakBytes"],112*M)
        self.assertEqual(r["overlapPeakBytes"],148*M)
        self.assertTrue(r["fenceFirstWithinModel"])
        self.assertFalse(r["overlapWithinModel"])

    def test_no_credit_before_fence(self):
        c,h=uniform(12*M,16*M)
        r=transition((0,0),(1,0),c,h)
        self.assertEqual(r["overlapPeakBytes"]-r["fenceFirstPeakBytes"],r["retiringBytes"])

    def test_source_held(self):
        c,h=uniform()
        h[(0,0)]["status"]="review"
        r=transition((0,0),(1,0),c,h)
        self.assertFalse(r["fenceFirstWithinModel"])
        self.assertIn("source-held",r["endpointReasons"])

    def test_target_held(self):
        c,h=uniform()
        h[(1,0)]["status"]="review"
        r=transition((0,0),(1,0),c,h)
        self.assertFalse(r["overlapWithinModel"])
        self.assertIn("target-held",r["endpointReasons"])

    def test_request_bound(self):
        c,h=uniform()
        c[(2,0)]["requestBytes"]=REQUEST_BUDGET+1
        r=transition((0,0),(1,0),c,h)
        self.assertEqual(r["oversizedNewCells"],[[2,0]])
        self.assertFalse(r["fenceFirstWithinModel"])

    def test_equal_budget_allowed(self):
        c,h=uniform(10*M,18*M)
        r=transition((0,0),(1,0),c,h)
        self.assertEqual(r["overlapPeakBytes"],HALO_BUDGET)
        self.assertTrue(r["overlapWithinModel"])

    def test_directed_components(self):
        a,b,c=(0,0),(1,0),(2,0)
        edges=[dict(source=a,target=b,ok=True),dict(source=b,target=a,ok=True),
               dict(source=b,target=c,ok=True)]
        self.assertEqual(connected_components({a,b,c},edges,"ok"),[[a,b],[c]])

    def test_all_connected(self):
        c,h=uniform()
        edges=[transition(a,b,c,h) for a,b in pairs(CARDINAL)]
        self.assertEqual(len(connected_components(CENTERS,edges,"overlapWithinModel")[0]),49)
        self.assertEqual(summarize_edges(edges)["overlapEdges"],168)

    def test_invalid_parent_accounting(self):
        c,h=uniform()
        for k,r in c.items():
            r.update(x=k[0],z=k[1],gpuBufferModel=4*M,nativeMeasured=4*M,
                     decodePeak=12*M,layerPeak=10*M,nativeInstallPeak=11*M)
        for k,r in h.items():
            final,peak,order=optimal_load(halo(k),c)
            r.update(x=k[0],z=k[1],residentBytes=final,scheduledPeakBytes=peak,
                     loadOrder=[list(i) for i in order],requestHeldCells=[],reasons=[])
        scenario=dict(cells=list(c.values()),halos=list(h.values()),halosWithinModel=49)
        validate_scenario(scenario)
        h[(0,0)]["residentBytes"]+=1
        with self.assertRaises(ValueError):validate_scenario(scenario)


if __name__=="__main__":
    unittest.main()
