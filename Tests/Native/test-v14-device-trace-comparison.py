import copy,importlib.util,unittest
from pathlib import Path
path=Path(__file__).resolve().parents[2]/"Tools/CI/compare-v14-device-traces.py"
spec=importlib.util.spec_from_file_location("comparison",path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
def fixture(commit,footprint):
    hist={"bins":[0]*501,"count":3600};hist["bins"][20]=3600
    t={"profile":"balanced","requestedFPS":30,"renderScale":100,"shadowSize":2048}
    ledger={"allocationReservedBytes":0,"trackedGPUResidentBytes":1000,"trackedGPUInFlightBytes":100,"trackedGPURetiredBytes":0}
    samples=[dict(active=True,continuous=True,duration=1,footprint=footprint,metalAllocated=1000,headroom=1000,completedFPS=30,mode="walk",pressure=0,thermal=0,travelMeters={"walk":200*i/120},perf10={"memoryLedger":ledger,"tuning":t,"lowPowerMode":False}) for i in range(121)]
    return {"schema":1,"candidateRuntime":True,"device":{"model":"iPhone14,2","commit":commit*40,"systemVersion":"26.0","physicalMemory":6000000000,"maximumFramesPerSecond":120},"deviceTrace":{"schema":1,"recording":False,"capacityReached":False,"samples":samples,"cpu":hist,"gpu":hist,"presentation":{"observed":3600,"intervals":hist}}}
meta={"baseline":{"route":"fixture-only","settings":"balanced"},"candidate":{"route":"fixture-only","settings":"balanced"}}
class Comparison(unittest.TestCase):
    def test_pass_is_not_release_certification(self):
        r=m.compare(fixture("a",1000),fixture("b",800),meta)
        self.assertTrue(r["comparisonPass"]);self.assertFalse(r["releaseCertified"])
    def test_memory_regression_fails(self):
        self.assertFalse(m.compare(fixture("a",1000),fixture("b",950),meta)["comparisonPass"])
    def test_simulator_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["device"]["model"]="arm64"
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_missing_memory_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"][12]["footprint"]=None
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_quality_regression_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"][0]["perf10"]["tuning"]["renderScale"]=70
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_short_trace_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"]=b["deviceTrace"]["samples"][:15]
        with self.assertRaises(ValueError):m.compare(a,b,meta)
if __name__=="__main__":unittest.main()
