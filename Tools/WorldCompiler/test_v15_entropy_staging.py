import unittest
from audit_v15_entropy_staging import decode_peak,estimate,COLUMN_SCRATCH,ZLIB_SCRATCH,CONTROL

def row(mode,s,i,n):
    return dict(mode=mode,bytes=s,intermediateBytes=i,sourceBytes=n)

def resource(mode,s,i,n):
    r=row(mode,s,i,n)
    return dict(r,decode=decode_peak(r))


class StagingTests(unittest.TestCase):
    def test_raw_alias_not_double_counted(self):
        self.assertEqual(decode_peak(row("raw",200,200,200))["peakBytes"],200+CONTROL)
    def test_column_lifetimes(self):
        result=decode_peak(row("column",100,100,500))
        self.assertEqual(result["peakBytes"],600+COLUMN_SCRATCH+CONTROL)
    def test_zlib_raw_lifetimes(self):
        result=decode_peak(row("zlib-raw",50,500,500))
        self.assertEqual(result["peakBytes"],550+ZLIB_SCRATCH+CONTROL)
    def test_combined_lifetimes(self):
        result=decode_peak(row("zlib-column",50,100,500))
        self.assertEqual(result["inflateBytes"],150+ZLIB_SCRATCH+CONTROL)
        self.assertEqual(result["columnBytes"],650+COLUMN_SCRATCH+CONTROL)
        self.assertEqual(result["peakBytes"],max(result["inflateBytes"],result["columnBytes"]))
    def test_invalid_sizes(self):
        for r in (row("raw",1,2,2),row("column",5,4,10),row("zlib-raw",1,2,3),
                  row("zlib-column",10,5,20),row("invalid",1,1,1),row("raw",0,0,0)):
            with self.assertRaises(ValueError):decode_peak(r)
    def fixture(self):
        old=dict(gpuBufferModel=1000000,nativeMeasured=500000,finalBytes=1500000,
                 requestBytes=2500000,roadDecodePeak=2500000,legacyLayerPeak=2000000,
                 nativeInstallPeak=2400000,flatDecodePeak=1800000)
        source=dict(contactBytes=360000,contactTriangles=10000,foundationBytes=100000,
                    groundBoxes=2,airBoxes=3)
        r=dict(roads=[resource("zlib-column",30000,90000,200000),resource("raw",10000,10000,10000)],
               context=resource("column",10000,10000,60000),foundation=resource("zlib-raw",10000,100000,100000),
               native=resource("raw",100,100,100))
        return old,source,r
    def test_preserve_old_phases(self):
        old,source,r=self.fixture()
        value=estimate(old,source,r)
        self.assertEqual(value["finalBytes"],old["finalBytes"])
        self.assertGreaterEqual(value["requestBytes"],old["requestBytes"]+source["contactBytes"])
        self.assertEqual(value["nativeMeasured"],old["nativeMeasured"])
    def test_outer_charge_can_dominate(self):
        old,source,r=self.fixture()
        r["roads"]=[resource("zlib-column",500000,2000000,4000000)]
        value=estimate(old,source,r)
        self.assertGreater(value["additionalOuterCharge"],0)
        self.assertEqual(value["dominantPhase"],"outerRoadPeak")
    def test_reconstruction_charged(self):
        old,source,r=self.fixture()
        source["foundationBytes"]=4000000
        value=estimate(old,source,r)
        self.assertEqual(value["dominantPhase"],"foundationReconstructionPeak")
        self.assertGreaterEqual(value["requestBytes"],8000000)
    def test_bad_native_receipt(self):
        old,source,r=self.fixture()
        old["nativeMeasured"]+=1
        with self.assertRaises(ValueError):estimate(old,source,r)
    def test_bad_contact_receipt(self):
        old,source,r=self.fixture()
        source["contactBytes"]+=1
        with self.assertRaises(ValueError):estimate(old,source,r)

if __name__=="__main__":unittest.main()
