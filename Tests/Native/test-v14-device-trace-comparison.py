import copy,importlib.util,unittest
from pathlib import Path
path=Path(__file__).resolve().parents[2]/"Tools/CI/compare-v14-device-traces.py"
spec=importlib.util.spec_from_file_location("comparison",path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
def fixture(commit,footprint):
    hist={"bins":[0]*501,"count":3600};hist["bins"][20]=3600
    t={"profile":"balanced","requestedFPS":30,"renderScale":100,"shadowSize":2048}
    ledger={"allocationReservedBytes":0,"trackedGPUResidentBytes":1000,"trackedGPUInFlightBytes":100,"trackedGPURetiredBytes":0}
    samples=[dict(active=True,continuous=i>0,duration=1 if i else 0,elapsed=i,epoch=1,completed=i*30,submitted=i*30,footprint=footprint,metalAllocated=1000,headroom=1000,completedFPS=30 if i else None,mode="walk",pressure=0,thermal=0,travelMeters={"walk":200*i/120},perf10={"memoryLedger":copy.deepcopy(ledger),"tuning":copy.deepcopy(t),"lowPowerMode":False}) for i in range(121)]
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
        a,b=fixture("a",1000),fixture("b",800);
        for s in b["deviceTrace"]["samples"][1:20]:s["perf10"]["tuning"]["renderScale"]=70
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_short_trace_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"]=b["deviceTrace"]["samples"][:15]
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_inflated_duration_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"][15]["duration"]=60
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_missing_pressure_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"][15]["pressure"]=None
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_inconsistent_fps_rejected(self):
        a,b=fixture("a",1000),fixture("b",800);b["deviceTrace"]["samples"][15]["completedFPS"]=60
        with self.assertRaises(ValueError):m.compare(a,b,meta)
    def test_transition_plateaus(self):
        a,b=fixture("a",1000),fixture("b",800)
        for i,s in enumerate(b["deviceTrace"]["samples"]):
            s["sceneDomain"]="indoor" if 20<=i%35<30 else "outdoor"
        # Three cycles with >=15 seconds outdoor on each return.
        for i,s in enumerate(b["deviceTrace"]["samples"]):
            s["sceneDomain"]="indoor" if any(lo<=i<hi for lo,hi in [(20,25),(45,50),(70,75)]) else "outdoor"
        policy={**meta,"requireTransitionEvidence":True}
        r=m.compare(a,b,policy);self.assertTrue(r["comparisonPass"]);self.assertEqual(r["candidate"]["transitionEvidence"]["cycles"],3)
        for s in b["deviceTrace"]["samples"][100:]:s["metalAllocated"]=50*1024*1024
        self.assertFalse(m.compare(a,b,policy)["comparisonPass"])
    def test_transition_discontinuity_rejected(self):
        rows=fixture("b",800)["deviceTrace"]["samples"][1:]
        for i,s in enumerate(rows):
            s["sceneDomain"]="indoor" if any(lo<=i<hi for lo,hi in [(20,25),(45,50),(70,75)]) else "outdoor"
        self.assertTrue(m.transition_report(rows)["passGate"])
        self.assertFalse(m.transition_report(rows[:40]+rows[41:])["passGate"])
    def test_missing_transition_evidence_is_not_pass(self):
        a,b=fixture("a",1000),fixture("b",800)
        self.assertFalse(m.compare(a,b,{**meta,"requireTransitionEvidence":True})["comparisonPass"])
if __name__=="__main__":unittest.main()
