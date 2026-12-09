import unittest
from audit_v15_combined_visual_residency import combined_estimate,compact_layer_allocation,flat_decode_scratch
from analyze_v15_complete_stream_residency import rounded

class CombinedTests(unittest.TestCase):
    def setUp(self):
        self.source=dict(contextTriangles=1000,foundationTriangles=500,contactBytes=36000,groundBoxes=5,airBoxes=6)
        self.flat=dict(context=dict(vertices=501,vertexBytes=8016,indexBytes=6000,renderBytes=14016,
                                    bytes=14048,mode=2),
                       foundation=dict(vertices=300,vertexBytes=4800,indexBytes=3000,renderBytes=7800,
                                       bytes=7832,mode=2))
        self.face=dict(gpuBufferModel=300000,nativeMeasured=100000,finalBytes=400000,
                       decodePeak=600000,layerPeak=500000,nativeInstallPeak=480000)
    def test_rounding(self):
        self.assertEqual(compact_layer_allocation(self.flat["context"],4096),16384)
    def test_exact_gpu_delta(self):
        c=combined_estimate(self.source,self.flat,self.face,4096,96)
        before=rounded(48000,4096)+rounded(24000,4096)
        after=16384+12288
        self.assertEqual(c["gpuDifferenceBytes"],after-before)
        self.assertEqual(c["finalBytes"],400000+after-before)
        self.assertEqual(c["nativeMeasured"],100000)
    def test_all_phases(self):
        c=combined_estimate(self.source,self.flat,self.face,4096,96)
        self.assertEqual(c["requestBytes"],max(c[k] for k in ("finalBytes","roadDecodePeak","legacyLayerPeak",
                                                            "nativeInstallPeak","flatDecodePeak")))
    def test_raw_no_dedup(self):
        x=dict(vertices=3,vertexBytes=48,indexBytes=0,renderBytes=48,bytes=80,mode=0)
        self.assertEqual(flat_decode_scratch(x,64),flat_decode_scratch(x,128))
        self.assertEqual(compact_layer_allocation(x,4096),4096)
    def test_native_tamper(self):
        self.face["finalBytes"]+=1
        with self.assertRaises(ValueError):combined_estimate(self.source,self.flat,self.face,4096,96)
    def test_alignment_can_expand(self):
        # A one-face layer can require a second buffer even when payload shrinks.
        row=dict(vertexBytes=16,indexBytes=6)
        self.assertGreater(compact_layer_allocation(row,4096),rounded(48,4096))

if __name__=="__main__":unittest.main()
