import importlib.util
import pathlib
import tempfile
import unittest

ROOT=pathlib.Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location("verify",ROOT/"Tools/CI/verify-v15-pickup-review.py")
v=importlib.util.module_from_spec(spec);spec.loader.exec_module(v)

class ReviewPreflight(unittest.TestCase):
    def entry(self,w,h):
        out={"width":w,"height":h,"format":"astc4x4","transfer":"linear","mips":[]}
        offset=0
        for i in range(max(w,h).bit_length()):
            a,b=max(1,w>>i),max(1,h>>i)
            row=((a+3)//4)*16;size=row*((b+3)//4)
            out["mips"].append(dict(level=i,width=a,height=b,offset=offset,bytes=size,bytesPerRow=row))
            offset+=size
        out["bytes"]=offset
        return out
    def test_full_mips(self):
        for w,h in [(256,1024),(2048,2048),(256,256),(1,1),(7,13)]:
            entry=self.entry(w,h)
            self.assertEqual(v.verify_mips(entry),entry["bytes"])
    def test_truncated_mips(self):
        entry=self.entry(2048,2048);entry["mips"].pop()
        with self.assertRaises(ValueError):v.verify_mips(entry)
    def test_offset(self):
        entry=self.entry(256,1024);entry["mips"][1]["offset"]+=16
        with self.assertRaises(ValueError):v.verify_mips(entry)
    def test_bad_path(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(ValueError):v.regular(pathlib.Path(root),"../lod0.json",16)
    def test_symlink(self):
        with tempfile.TemporaryDirectory() as root:
            p=pathlib.Path(root);(p/"raw").write_bytes(b"x")
            (p/"lod0.json").symlink_to(p/"raw")
            with self.assertRaises(ValueError):v.regular(p,"lod0.json",16)
    def test_wrong_root(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(ValueError):v.verify(pathlib.Path(root))
    def test_workflow(self):
        v.workflow_contract()
if __name__=="__main__":unittest.main()
