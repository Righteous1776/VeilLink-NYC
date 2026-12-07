import copy,hashlib,importlib.util,json,tempfile,unittest
from pathlib import Path
p=Path(__file__).resolve().parents[2]/"Tools/CI/verify-v14-prepack.py"
spec=importlib.util.spec_from_file_location("gate",p);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
class Gate(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name);self.sha="a"*40
        self.v,self.a,self.u=[self.root/n for n in ("visual","authored","ui")]
        for r in (self.v,self.a,self.u):r.mkdir()
        image=b"x"*2000;h=hashlib.sha256(image).hexdigest()
        for n in ("initial.png","resume-frame.png","old.png","new.png"):(self.v/n).write_bytes(image)
        (self.a/"candidate-frame.png").write_bytes(image)
        common=dict(commit=self.sha,candidate="V14-RC1",bundleID="com.zeostudio.VeilLinkNYC.nativeRC",version="0.14.0")
        initial=dict(common,configuration="NativeRC",runtime_session="a",runtime_failure=False,metric_samples=5,gpu_completed_street_triangles=200,gpu_completed_furniture_instances=1,gpu_completed_tree_instances=1,screenshot="initial.png",screenshotSHA256=h)
        initial.update({k:True for k in ("pass","actual_landscape","runtime_gate","same_command_first_frame","gpu_culling_selftest","gpu_counts_valid","gpu_shadow_selftest","gpu_hdr_selftest","gpu_screen_selftest","vehicle_counts_valid")})
        self.write(self.v,"result.json",initial)
        self.write(self.v,"resume-result.json",dict(common,**{"pass":True},checkpoint_restored=True,new_first_frame=True,failure=False,session="b",screenshotSHA256=h))
        for name in ("facade-ab.json","liberty-ab.json"):
            self.write(self.v,name,{"commit":self.sha,"pass":True,"captures":{"legacy":{"image":"old.png","sha256":h,"geometry":1,"session":"a"},"native":{"image":"new.png","sha256":h,"geometry":1,"session":"b"}}})
        self.write(self.a,"candidate-result.json",dict(commit=self.sha,**{"pass":True},firstFrame=True,failure=False,session="c",frames=3,observed=dict(synchronizedSignals=1,roadMaps=1,propReady=2,traffic=1)))
        self.write(self.u,"summary.json",dict(passedTests=10,failedTests=0))
        self.write(self.u,"tests.json",[dict(nodeIdentifier=n+"()",result="Passed") for n in sorted(m.REQUIRED)])
        self.manifest=dict(commit=self.sha,candidate="V14-RC1",configuration="NativeRC",runtimeDefault="legacy",runtimeOptIn=True,passedTests=10,failedTests=0,requiredPassedTests=sorted(m.REQUIRED))
        self.refresh()
        self.audit=dict(timesSquare=dict(targetedRepair={"pass":True,"centerSamples":4,"nonRoadCenterSamples":0}))
    def write(self,r,n,d):(r/n).write_text(json.dumps(d))
    def refresh(self):
        self.manifest.update(summarySHA256=m.digest(self.u,"summary.json"),testsSHA256=m.digest(self.u,"tests.json"));self.write(self.u,"manifest.json",self.manifest)
    def check(self):return m.check(self.sha,self.v,self.a,self.u,self.audit)
    def change(self,r,n,k,v):
        d=m.read(r,n);d[k]=v;self.write(r,n,d)
    def test_pass_not_release(self):
        a=self.check();self.assertTrue(a["prepackAutomatedPass"]);self.assertFalse(a["releaseAllowed"])
    def test_mixed_commit(self):
        self.change(self.a,"candidate-result.json","commit","b"*40)
        with self.assertRaises(ValueError):self.check()
    def test_missing_interior_even_with_rehashed_test_file(self):
        d=m.read(self.u,"tests.json");self.write(self.u,"tests.json",[x for x in d if "testV14AllAuthoredInteriorGPU" not in x["nodeIdentifier"]]);self.refresh()
        with self.assertRaises(ValueError):self.check()
    def test_screenshot_corruption(self):
        (self.v/"initial.png").write_bytes(b"changed")
        with self.assertRaises(ValueError):self.check()
    def test_runtime_fault(self):
        self.change(self.a,"candidate-result.json","failure",True)
        with self.assertRaises(ValueError):self.check()
    def test_road_regression(self):
        self.audit["timesSquare"]["targetedRepair"]["nonRoadCenterSamples"]=1
        with self.assertRaises(ValueError):self.check()
    def test_same_session_resume(self):
        self.change(self.v,"resume-result.json","session","a")
        with self.assertRaises(ValueError):self.check()
if __name__=="__main__":unittest.main()
