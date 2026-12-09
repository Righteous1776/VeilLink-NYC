import itertools
import unittest
from analyze_v15_complete_stream_residency import rounded, gpu_bytes, page_scratch, estimate, schedule_peak, halo_analysis
from compile_v15_complete_urban import HALO_BUDGET, REQUEST_BUDGET

class ResidencyTests(unittest.TestCase):
    def setUp(self):
        self.p=[dict(vertices=100,triangles=50,bytes=3232)]
        self.r=dict(contextTriangles=12,foundationTriangles=2,contactBytes=900,
                    contextBytes=20+12*48,foundationBytes=36+2*48,
                    groundBoxes=0,airBoxes=0)
    def test_buffer_rounding(self):
        self.assertEqual(rounded(0,4096),0)
        self.assertEqual(rounded(4097,4096),8192)
        self.assertEqual(gpu_bytes(self.r,self.p,4096),6*4096)
    def test_memory_components(self):
        a=estimate(self.r,self.p,1024,4096,64)
        self.assertEqual(a["finalBytes"],a["gpuBufferModel"]+1024)
        self.assertGreaterEqual(a["requestBytes"],a["finalBytes"])
        self.assertGreater(page_scratch(self.p[0],96),page_scratch(self.p[0],64))
        b=estimate(self.r,self.p,1024,65536,128)
        self.assertGreater(b["requestBytes"],a["requestBytes"])
    def test_optimal_order(self):
        data=[((0,0),dict(finalBytes=10,requestBytes=15)),
              ((0,1),dict(finalBytes=6,requestBytes=17)),
              ((1,0),dict(finalBytes=12,requestBytes=14)),
              ((1,1),dict(finalBytes=7,requestBytes=9))]
        def peak(order):
            r=p=0
            for _,v in order:p=max(p,r+v["requestBytes"]);r+=v["finalBytes"]
            return p
        final,value,order=schedule_peak(data)
        self.assertEqual(final,35)
        self.assertEqual(value,min(peak(x) for x in itertools.permutations(data)))
        self.assertEqual(order[0],(0,1))
    def test_request_vs_residency(self):
        cells={(x,z):dict(finalBytes=100,requestBytes=200) for x in range(-4,5) for z in range(-4,5)}
        self.assertEqual(sum(h["status"]=="within-model" for h in halo_analysis(cells)),49)
        cells[(0,0)]["requestBytes"]=REQUEST_BUDGET+1
        self.assertEqual(sum("per-request" in h.get("reasons",[]) for h in halo_analysis(cells)),9)
        cells[(0,0)]=dict(finalBytes=HALO_BUDGET,requestBytes=HALO_BUDGET)
        self.assertEqual(sum("final-residency" in h.get("reasons",[]) for h in halo_analysis(cells)),9)
    def test_missing_geometry(self):
        cells={(x,z):dict(finalBytes=100,requestBytes=200) for x in range(-4,5) for z in range(-4,5)}
        del cells[(0,0)]
        self.assertEqual(sum(h["status"]=="geometry-review" for h in halo_analysis(cells)),9)
    def test_invalid_model(self):
        with self.assertRaises(ValueError):schedule_peak([((0,0),dict(finalBytes=5,requestBytes=4))])

if __name__=="__main__":unittest.main()
