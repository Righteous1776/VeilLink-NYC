import copy,hashlib,importlib.util,json,tempfile,unittest,uuid
from pathlib import Path
spec=importlib.util.spec_from_file_location("gate",Path(__file__).parents[1]/"Scripts/verify-v7-runtime.py")
gate=importlib.util.module_from_spec(spec);spec.loader.exec_module(gate)
class Fixtures(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name);self.session=str(uuid.uuid4());self.p=self.root/"journal.jsonl"
        self.header=dict(schema=2,sessionID=self.session,droppedNormal=0,droppedCritical=0,rejected=0,storageError=False)
        self.rows=[]
        for i in range(1,4):
            sid=str(uuid.uuid4());pixels=bytes([10,30,50,255,100,120,150,255]*8)
            (self.root/(sid+".rgba")).write_bytes(pixels)
            e=dict(viewportRevision=3,width=844,height=390,completedFrames=i,simulationTick=i*2,submittedFrames=i,
                   completionKind="gpu-completed",visualEvidence="verified",visualSampleID=sid,requestToken=i)
            self.add("visual",i*4000,dict(e,artifactSHA256=hashlib.sha256(pixels).hexdigest()))
            if i==3:self.add("checkpoint",i*4000,dict(e,checkpointSequence=1))
            self.add("heartbeat",i*4000,dict(e,**({"checkpointSequence":1} if i==3 else {})))
    def tearDown(self):self.temp.cleanup()
    def add(self,code,t,e):
        self.rows.append(dict(schema=2,sessionID=self.session,generation=2,lifecycleEpoch=4,seq=len(self.rows)+1,
          monotonicElapsedMs=t,activeElapsedMs=t,state="proving",source="native",code=code,quality="original",backend="webgl2",evidence=e))
    def write(self):
        self.p.write_text("".join(json.dumps(r)+"\n" for r in [self.header,*self.rows]))
    def verify(self):
        return gate.verify(self.p,self.root,self.session,2,4,3,844,390,"webgl2")
    def reject(self):
        self.write()
        with self.assertRaises(ValueError):self.verify()
    def test_QA01_valid_correlated_fixture(self):
        self.write();self.assertEqual(self.verify()["samples"],3)
    def test_QA02_truncated(self):
        self.write();self.p.write_bytes(self.p.read_bytes()[:-1])
        with self.assertRaises(ValueError):self.verify()
    def test_QA02_bad_json(self):
        self.write();self.p.write_bytes(self.p.read_bytes()+b"{bad}\n")
        with self.assertRaises(ValueError):self.verify()
    def test_QA02_stale_generation(self):
        self.rows[-1]["generation"]=1;self.reject()
    def test_QA02_stale_epoch(self):
        self.rows[-1]["lifecycleEpoch"]=3;self.reject()
    def test_QA02_foreign_session(self):
        self.rows[-1]["sessionID"]=str(uuid.uuid4());self.reject()
    def test_QA02_missing_checkpoint(self):
        self.rows[-1]["evidence"].pop("checkpointSequence");self.reject()
    def test_QA02_direct(self):
        self.rows[-1]["quality"]="compatibility-direct";self.reject()
    def test_QA02_wrong_viewport(self):
        self.rows[-1]["evidence"]["viewportRevision"]=2;self.reject()
    def test_QA02_gap(self):
        self.rows[-1]["seq"]+=1;self.reject()
    def test_QA02_drop(self):
        self.header["droppedNormal"]=1;self.reject()
    def test_QA02_reused_probe(self):
        self.rows[-1]["evidence"]["requestToken"]=2;self.reject()
    def test_QA02_checkpoint_wrong_tick(self):
        self.rows[-2]["evidence"]["simulationTick"]=99;self.reject()
    def test_QA02_fault_after_proof(self):
        self.add("fault",13000,{});self.reject()
    def test_QA03_black_with_valid_hash(self):
        r=self.rows[-3]["evidence"];p=self.root/(r["visualSampleID"]+".rgba")
        p.write_bytes(bytes(64));r["artifactSHA256"]=hashlib.sha256(bytes(64)).hexdigest();self.reject()
    def test_QA03_missing_pixel_artifact(self):
        (self.root/(self.rows[-1]["evidence"]["visualSampleID"]+".rgba")).unlink();self.reject()
    def test_QA03_wrong_hash(self):
        self.rows[-3]["evidence"]["artifactSHA256"]="a"*64;self.reject()
    def test_QA03_unverified_visual(self):
        self.rows[-1]["evidence"]["visualEvidence"]="unverified";self.reject()
    def test_QA03_queue_only(self):
        self.rows[-1]["evidence"]["completionKind"]="submitted-only";self.reject()
if __name__=="__main__":unittest.main(verbosity=2)
