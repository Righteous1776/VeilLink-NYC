#!/usr/bin/env python3
"""Offline adversarial fixtures for same-run scene archive staging."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
import warnings
import zipfile

spec = importlib.util.spec_from_file_location("scene",Path(__file__).with_name("stage-v15-scene-artifact.py"))
scene = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scene)

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

class Contract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.commit = "a"*40
        self.meta = {"id":9,"name":scene.NAME,"expired":False,"digest":"sha256:"+"b"*64,
                     "size_in_bytes":123,"workflow_run":{"id":7,"head_sha":self.commit}}

    def test_metadata(self):
        self.assertEqual(scene.expected_artifact(self.meta,9,"b"*64,7,self.commit),123)
        for key,value in [("id",10),("expired",True),("name","other"),("digest","sha256:"+"c"*64),
                          ("size_in_bytes",scene.CAP+1),("workflow_run",{"id":8,"head_sha":self.commit}),
                          ("workflow_run",{"id":7,"head_sha":"c"*40})]:
            bad = dict(self.meta,**{key:value})
            with self.subTest(key=key,value=value),self.assertRaises(ValueError):
                scene.expected_artifact(bad,9,"b"*64,7,self.commit)

    def archive(self, entries):
        archive = self.root/"fixture.zip"
        with warnings.catch_warnings():
            warnings.simplefilter("ignore",UserWarning)
            with zipfile.ZipFile(archive,"w") as out:
                for name,data in entries:
                    out.writestr(name,data)
        dest = self.root/"extracted"
        dest.mkdir()
        return archive,dest

    def test_safe_extract(self):
        archive,dest = self.archive([("V15Scenes/file",b"abc"),("V15SceneIntake/INTAKE.json",b"{}")])
        self.assertEqual(scene.extract(archive,dest),(2,5))
        self.assertEqual((dest/"V15Scenes/file").read_bytes(),b"abc")

    def test_traversal(self):
        archive,dest = self.archive([("V15Scenes/../../escape",b"x")])
        with self.assertRaises(ValueError):
            scene.extract(archive,dest)
        self.assertFalse((self.root/"escape").exists())

    def test_duplicate(self):
        archive,dest = self.archive([("V15Scenes/file",b"a"),("V15Scenes/FILE",b"b")])
        with self.assertRaises(ValueError):
            scene.extract(archive,dest)

    def test_unexpected_root(self):
        archive,dest = self.archive([("VeilLinkNYC.app/executable",b"x")])
        with self.assertRaises(ValueError):
            scene.extract(archive,dest)

    def test_symlink(self):
        row=zipfile.ZipInfo("V15Scenes/link")
        row.create_system=3
        row.external_attr=0o120777<<16
        archive,dest=self.archive([(row,b"/tmp")])
        with self.assertRaises(ValueError):
            scene.extract(archive,dest)

    def write(self, name, raw):
        path=self.root/name
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(raw)
        return path

    def write_json(self,name,doc):
        return self.write(name,json.dumps(doc,sort_keys=True).encode())

    def bundle(self):
        source=b"original"; rig=b"rigged"; audio=b"audio"; geom=b"geometry"; texture=b"texture"; gpu=b"gpu"
        lock={"stagingCommit":self.commit,"archives":[{"assets":[
          {"path":"prop/lod0.glb","sha256":sha(source),"bytes":len(source),"license":"CC0-1.0","skins":0,"animations":[],"lod":0},
          {"path":"walker/lod0.glb","sha256":sha(rig),"bytes":len(rig),"license":"CC0-1.0","skins":1,"animations":["walk"],"lod":0},
          {"path":"cafe.flac","sha256":sha(audio),"bytes":len(audio),"license":"CC0-1.0"}]}]}
        entries=[]
        for asset,folder,classification in zip(lock["archives"][0]["assets"],
          ("StaticSource","RiggedSource","Audio"),
          ("static-conversion-input","rigged-source-preserved","offline-cafe-ambience")):
            entries.append({"path":folder+"/"+asset["path"],"bytes":asset["bytes"],"sha256":asset["sha256"],
                            "license":asset["license"],"classification":classification})
        self.write_json("V15SceneIntake/INTAKE.json",{"stagingCommit":self.commit,"records":entries})
        self.write("V15SceneIntake/RiggedSource/walker/lod0.glb",rig)
        self.write("V15SceneIntake/Audio/cafe.flac",audio)
        self.write("V15Scenes/prop/lod0.meshbin",geom)
        idx=self.write_json("V15Scenes/prop/lod0.json",{"source":"prop/lod0.glb","sourceSHA256":sha(source),
            "triangles":13,"geometry":{"sha256":sha(geom),"bytes":len(geom)}})
        self.write("V15Scenes/textures/source.ktx2",texture)
        self.write("V15Scenes/GPU/source.gpu",gpu)
        self.write_json("V15Scenes/CONVERSION_MANIFEST.json",{"records":[{
            "id":"prop","lod":0,"source":"prop/lod0.glb","sourceSHA256":sha(source),"sourceBytes":len(source),
            "geometry":"prop/lod0.meshbin","geometrySHA256":sha(geom),"geometryBytes":len(geom),
            "index":"prop/lod0.json","indexSHA256":scene.digest(idx),"triangles":13}],
            "textures":[{"path":"textures/source.ktx2","sha256":sha(texture),"bytes":len(texture),"mimeType":"image/ktx2"}]})
        self.write_json("V15Scenes/GPU/GPU_TEXTURE_MANIFEST.json",{"textures":[{"sourceSHA256":sha(texture),
            "path":"source.gpu","sha256":sha(gpu),"bytes":len(gpu)}]})
        return lock

    def test_source_geometry_texture_and_recovery(self):
        lock=self.bundle()
        receipt=scene.verify_bundle(self.root,lock)
        self.assertEqual(receipt["staticVariants"],1)
        self.assertEqual(receipt["stagedFiles"],9)
        for name in ("V15Scenes/prop/lod0.meshbin","V15Scenes/prop/lod0.json","V15Scenes/GPU/source.gpu",
                     "V15Scenes/textures/source.ktx2","V15SceneIntake/RiggedSource/walker/lod0.glb",
                     "V15SceneIntake/Audio/cafe.flac"):
            path=self.root/name
            data=path.read_bytes()
            path.write_bytes(b"!"*len(data))
            with self.subTest(name=name),self.assertRaises(ValueError):
                scene.verify_bundle(self.root,lock)
            path.write_bytes(data)
            self.assertEqual(scene.verify_bundle(self.root,lock)["originals"],3)

    def test_missing_texture_coverage(self):
        lock=self.bundle()
        self.write_json("V15Scenes/GPU/GPU_TEXTURE_MANIFEST.json",{"textures":[]})
        with self.assertRaises(ValueError):
            scene.verify_bundle(self.root,lock)

    def test_missing_intake_coverage(self):
        lock=self.bundle()
        path=self.root/"V15SceneIntake/INTAKE.json"
        data=json.loads(path.read_bytes())
        data["records"].pop()
        self.write_json("V15SceneIntake/INTAKE.json",data)
        with self.assertRaises(ValueError):
            scene.verify_bundle(self.root,lock)

    def test_unexpected_extra_file_rejected_and_recovery(self):
        lock=self.bundle()
        extra=self.write("V15Scenes/extra/unverified.txt",b"smuggled")
        with self.assertRaises(ValueError):
            scene.verify_bundle(self.root,lock)
        extra.unlink()
        extra.parent.rmdir()
        self.assertEqual(scene.verify_bundle(self.root,lock)["staticVariants"],1)
        static=self.write("V15SceneIntake/StaticSource/prop/lod0.glb",b"original")
        with self.assertRaises(ValueError):
            scene.verify_bundle(self.root,lock)
        static.unlink()
        static.parent.rmdir()
        static.parent.parent.rmdir()
        self.assertEqual(scene.verify_bundle(self.root,lock)["originals"],3)

    def test_world_interaction_trigger_covers_scene_inputs(self):
        workflow=Path(__file__).resolve().parents[2]/".github/workflows/v15-world-interaction.yml"
        text=workflow.read_text()
        required=[
            "Apps/NYC-iOS/NativeV8/**",
            "Tests/Native/UITests/**",
            "Tools/CI/prepare-v15-scenes.py",
            "Tools/CI/convert-v15-transport.mjs",
            "Tools/CI/transcode-v15-transport.mjs",
            "Tools/CI/v15-scenes-lock.json",
            "Tests/Native/TransportAssetHarness/**",
            "Tools/CI/stage-v15-scene-artifact.py",
            "Tools/CI/test-v15-scene-artifact.py",
            "Tools/CI/stage-v15-retail-props.py",
            "Tools/CI/analyze-v15-care-navigation.py",
            "Tools/CI/analyze-v15-civic.py",
            "Tools/WorldCompiler/prepare-app-icon.py",
            "project.yml",
            "Assets/**",
        ]
        for entry in required:
            with self.subTest(entry=entry):
                self.assertIn("'" + entry + "'",text)

if __name__=="__main__":
    unittest.main()
