#!/usr/bin/env python3
"""Exercise real pickup provenance and same-run app membership.

These synthetic byte fixtures only test the Python input contract. They
are not native geometry, GPU data, visual evidence, or release acceptance.
The Ubuntu producer and Apple pixel test consume the actual source assets.
"""
from __future__ import annotations

import copy
import importlib.util
import io
import json
from pathlib import Path
import shutil
import sys
import unittest
import zipfile

sys.dont_write_bytecode = True
HERE=Path(__file__).resolve().parent


def load(name):
    spec=importlib.util.spec_from_file_location(name,HERE/(name+".py"))
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


base=load("test-v15-road-rebuild")
consumer=load("v15-pickup-simulator-inputs")
scope=load("v15-pickup-scope")
v=consumer.pickup
p=v.provenance
RUN=base.RUN
ROAD_ID=base.ARTIFACT_ID
PICKUP_ID=ROAD_ID+1


def zip_tree(root):
    stream=io.BytesIO()
    with zipfile.ZipFile(stream,"w",zipfile.ZIP_DEFLATED) as archive:
        for item in sorted(root.rglob("*")):
            if item.is_file():
                archive.writestr(item.relative_to(root).as_posix(),item.read_bytes())
    return stream.getvalue()


class PickupRebuild(unittest.TestCase):
    def setUp(self):
        self.road_fixture=base.RebuildTest()
        self.road_fixture.setUp()
        self.addCleanup(self.road_fixture.tearDown)
        fx=self.road_fixture
        self.repo,self.root=fx.repo,fx.root
        self.road_pack=fx.pack
        for name in p.INPUTS:
            base.put(self.repo,name,(base.REPO/name).read_bytes())
        base.git(self.repo,"add",".")
        base.git(self.repo,"-c","user.name=Fixture","-c","user.email=fixture@example.invalid",
                 "commit","-qm","pickup fixture dependencies")
        self.commit=base.git(self.repo,"rev-parse","HEAD")
        fx.inner.update(p.road.build_receipt(self.repo,self.commit,RUN))
        fx.write_inner(fx.inner)
        self.identity=p.build_receipt(self.repo,self.commit,RUN,self.road_pack)
        self.pickup_pack=self.root/"pickup"
        self.pickup_pack.mkdir()
        self.receipt=self.root/"PickupSimulatorInputs.json"
        self.api=self.root/"artifacts.json"
        self.app=self.root/"VeilLinkNYC.app"
        self.build_synthetic_pack()
        self.road_archive=zip_tree(self.road_pack)
        self.pickup_archive=zip_tree(self.pickup_pack)

    def build_synthetic_pack(self):
        files=[];textures=[]
        for i,dim in enumerate((2048,2048,2048,64,64,64)):
            key=base.digest(f"fixture texture {i}".encode())
            entry={"width":dim,"height":dim,"format":"astc4x4","transfer":"linear","mips":[]}
            offset=0
            for level in range(dim.bit_length()):
                w=max(1,dim>>level)
                row=((w+3)//4)*16
                size=row*((w+3)//4)
                entry["mips"].append(dict(level=level,width=w,height=w,offset=offset,
                                           bytes=size,bytesPerRow=row))
                offset+=size
            payload=bytes([i+1])*offset
            entry.update(sourceSHA256=key,path=key+".gpu",sha256=base.digest(payload),bytes=offset)
            textures.append(entry)
            files.append(base.put(self.pickup_pack,"GPU/"+entry["path"],payload))
        manifest={"schema":"nyc-gpu-textures.v1","status":"offline_transcoded_not_device_uploaded",
                  "textures":textures}
        files.append(base.put(self.pickup_pack,"GPU_TEXTURE_MANIFEST.json",base.encode(manifest)))
        derived=base.digest(b"derived fixture")
        # Find the exact original receipt extent without weakening the payload
        # invariant; the fake geometry is never passed to the Swift reader.
        fixed=sum(row["bytes"] for row in files)
        size=18018897-fixed-2000
        for _ in range(8):
            geo=b"G"*size
            index={"source":"futuristic-electric-pickup/derived-wheel-graft/lod0.glb",
                   "sourceSHA256":derived,"triangles":18175,
                   "geometry":{"path":"lod0.meshbin","bytes":size,"sha256":base.digest(geo)},
                   "images":[{"sha256":tex["sourceSHA256"]} for tex in textures]}
            raw=base.encode(index)
            graft={"schema":1,"recipe":v.RECIPE,"bodySourceSHA256":v.BODY,
                   "donorSourceSHA256":v.DONOR,"runtimeAdmitted":False,
                   "manualVisualReviewRequired":True,"boundaryClipping":True,
                   "candidateTriangles":18175,"indexSHA256":base.digest(raw),
                   "geometrySHA256":base.digest(geo)}
            report=base.encode(graft)
            difference=18018897-(fixed+len(geo)+len(raw)+len(report))
            if difference==0:break
            size+=difference
        self.assertEqual(difference,0)
        files.extend([base.put(self.pickup_pack,"lod0.json",raw),
                      base.put(self.pickup_pack,"lod0.meshbin",geo),
                      base.put(self.pickup_pack,"PICKUP_WHEEL_GRAFT.json",report)])
        self.inner={"schema":2,"graftRun":RUN,"gpuRun":RUN,"recipe":v.RECIPE,
                    "bodySourceSHA256":v.BODY,"donorSourceSHA256":v.DONOR,
                    "derivedSourceSHA256":derived,"triangles":18175,"runtimeAdmitted":False,
                    "fullTextureMips":True,"payloadBytes":18018897,"files":files,**self.identity}
        self.write_inner(self.inner)

    def write_inner(self, value):
        base.put(self.pickup_pack,"PICKUP_REVIEW_PACK.json",base.encode(value))

    def listing(self):
        def row(name,aid,raw):
            return {"name":name,"id":aid,"expired":False,"size_in_bytes":len(raw),
                    "digest":"sha256:"+base.digest(raw),
                    "archive_download_url":f"https://example.invalid/{aid}"}
        return {"total_count":2,"artifacts":[row(consumer.road.REBUILT_ARTIFACT,ROAD_ID,self.road_archive),
                                           row(p.ARTIFACT,PICKUP_ID,self.pickup_archive)]}

    def stage(self,listing=None,**kw):
        self.api.write_bytes(base.encode(listing or self.listing()))
        def fetch(url,_token):
            return self.road_archive if url.endswith(str(ROAD_ID)) else self.pickup_archive
        return consumer.stage(self.repo,self.commit,RUN,self.api,ROAD_ID,
                              base.digest(self.road_archive),kw.get("pickup_id",PICKUP_ID),
                              kw.get("pickup_sha",base.digest(self.pickup_archive)),self.receipt,
                              fetch=fetch,token="fixture")

    def test_stage_finalize_actual_membership_and_recovery(self):
        receipt=self.stage()
        self.assertFalse(receipt["runtimeAdmitted"])
        self.assertEqual(receipt["pickup"]["inventory"]["memberCount"],11)
        shutil.copytree(self.repo/"Build/NativeWorld",self.app/"NativeWorld")
        bad=self.app/consumer.PICKUP_ROOT/"lod0.meshbin"
        data=bad.read_bytes()
        bad.write_bytes(bytes([data[0]^1])+data[1:])
        with self.assertRaises(ValueError):
            consumer.finalize(self.repo,self.commit,RUN,self.app,self.receipt)
        bad.write_bytes(data)
        result=consumer.finalize(self.repo,self.commit,RUN,self.app,self.receipt)
        self.assertTrue(result["appMembershipVerified"])
        self.assertEqual(result["phase"],"finalized")
        self.assertEqual(result["road"]["appInventory"],receipt["road"]["inventory"])
        self.assertEqual(result["pickup"]["appInventory"],receipt["pickup"]["inventory"])

    def test_absent_expired_wrong_ids_and_api_digest(self):
        for kind in ("absent","expired","duplicate","bad-digest","bad-id"):
            payload=self.listing()
            args={}
            if kind=="absent":payload["artifacts"].pop();payload["total_count"]=1
            elif kind=="expired":payload["artifacts"][1]["expired"]=True
            elif kind=="duplicate":
                payload["artifacts"].append(dict(payload["artifacts"][1]));payload["total_count"]=3
            elif kind=="bad-digest":payload["artifacts"][1]["digest"]="sha256:"+"0"*64
            else:args["pickup_id"]=PICKUP_ID+1
            with self.assertRaises(ValueError,msg=kind):self.stage(payload,**args)
            self.assertFalse(self.receipt.exists())
            self.assertFalse((self.repo/"Build/NativeWorld").exists())

    def test_download_digest_and_size(self):
        chosen=consumer.exact_candidate(self.listing(),p.ARTIFACT,RUN,PICKUP_ID,
                                        base.digest(self.pickup_archive))
        consumer.verify_download(self.pickup_archive,chosen,base.digest(self.pickup_archive))
        with self.assertRaises(ValueError):
            consumer.verify_download(self.pickup_archive+b"x",chosen,base.digest(self.pickup_archive))
        corrupt=bytes([self.pickup_archive[0]^1])+self.pickup_archive[1:]
        with self.assertRaises(ValueError):
            consumer.verify_download(corrupt,chosen,base.digest(self.pickup_archive))

    def test_resealed_wrong_provenance_rejected_and_recovered(self):
        verify=lambda:v.verify(self.pickup_pack,RUN,self.commit,self.identity["recipeSHA256"],
                               self.identity["roadReceiptSHA256"])
        for key,value in (("schema",1),("gpuRun",RUN+1),("graftRun",49116991649),
                          ("producerCommit","0"*40),("sourceCommit","0"*40),
                          ("recipeSHA256","0"*64),("sourceLockSHA256","0"*64),
                          ("roadReceiptSHA256","0"*64),("runtimeAdmitted",True)):
            bad=copy.deepcopy(self.inner)
            bad[key]=value
            self.write_inner(bad)
            with self.assertRaises(ValueError,msg=key):verify()
        self.write_inner(self.inner)
        verify()
        with self.assertRaises(ValueError):v.verify(self.pickup_pack)

    def test_old_schema_remains_readable_but_not_new_evidence(self):
        old={k:v for k,v in self.inner.items() if k not in self.identity}
        old.update(schema=1,graftRun=49116991649,gpuRun=49115942310)
        self.write_inner(old)
        v.verify(self.pickup_pack)
        with self.assertRaises(ValueError):
            v.verify(self.pickup_pack,RUN,self.commit,self.identity["recipeSHA256"],
                     self.identity["roadReceiptSHA256"])

    def test_recipe_mutation_and_scope(self):
        path=self.repo/"Tools/CI/graft-v15-pickup-wheels.py"
        original=path.read_bytes()
        path.write_bytes(original+b"\n# fixture mutation\n")
        self.assertNotEqual(p.fingerprint(self.repo),self.identity["recipeSHA256"])
        with self.assertRaises(ValueError):
            p.build_receipt(self.repo,self.commit,RUN,self.road_pack)
        path.write_bytes(original)
        self.assertEqual(p.build_receipt(self.repo,self.commit,RUN,self.road_pack),self.identity)
        self.assertTrue(scope.relevant(["Apps/NYC-iOS/NativeV8/NYCV15PickupReviewPack.swift"]))
        self.assertTrue(scope.relevant(["Tools/CI/graft-v15-pickup-wheels.py"]))
        self.assertTrue(scope.relevant([".github/workflows/v15-pickup-pixels.yml"]))
        self.assertFalse(scope.relevant(["Docs/V15_BATCH04_UNIFIED_LEDGER.md"]))
        self.assertTrue(scope.decide(self.repo,"push","0"*40,"auto")[0])
        self.assertTrue(scope.decide(self.repo,"workflow_dispatch","","auto")[0])
        self.assertTrue(scope.decide(self.repo,"push",self.commit,"force")[0])
        self.assertFalse(scope.decide(self.repo,"push",self.commit,"auto")[0])


if __name__=="__main__":
    unittest.main(verbosity=2)
