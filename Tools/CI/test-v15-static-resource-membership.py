#!/usr/bin/env python3
"""Source and app membership regression, using synthetic tiny files."""
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "static_resources", Path(__file__).with_name("v15-static-resource-membership.py"))
s = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)

def manifest(path, value):
    put(path, json.dumps(value, sort_keys=True).encode())

def fixture(repo):
    body = b"offline fixture"
    put(repo/s.CITY/"index.html", body)
    manifest(repo/s.CITY/"manifest.json", dict(
        schema=1, three="0.187.0", runtimeCDN=False, runtimeRequiresInternet=False,
        sceneDetailReduced=False, cityBundleSHA256=digest(body), sha256=digest(body),
        bytes=len(body), bundledRegions=sorted(s.REGIONS)))
    regions = []
    for name in sorted(s.REGIONS):
        data = ("fixture "+name).encode()
        path = s.BOROUGHS+"/"+name+".json"
        put(repo/path, data)
        regions.append(dict(id=name, sourcePath=path, bytes=len(data), sha256=digest(data)))
    manifest(repo/s.BOROUGHS/"manifest.json", dict(
        schema="veillink-nyc-five-borough-catalog.v1",
        runtime=dict(gameMap=s.CITY+"/index.html", sha256=digest(body),
                     runtimeRequiresInternet=False), regions=regions))
    put(repo/s.ORIGINAL_LICENSE, b"fixture license")
    put(repo/s.NOTICES/"Slop-New-York-LICENSE.txt", b"fixture license")
    # The exact freely redistributable upstream notice is a real checked
    # fixture, not synthetic bytes with a mocked digest.
    put(repo/s.NOTICES/s.THREE_LICENSE,
        (Path(__file__).resolve().parents[2]/s.NOTICES/s.THREE_LICENSE).read_bytes())
    manifest(repo/"package-lock.json", {"packages":{"node_modules/three":{
        "version":"0.187.0","resolved":"https://registry.npmjs.org/three/-/three-0.187.0.tgz"}}})
    put(repo/s.NOTICES/"Attribution.txt",
        b"Slop New York, Three.js, NYC Open Data, OpenStreetMap, ODbL; not a complete review.")

class StaticTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name)/"repo"
        self.app = Path(self.tmp.name)/"Fake.app"
        fixture(self.repo)
        for path, name in ((s.CITY,"City"),(s.BOROUGHS,"Boroughs"),(s.NOTICES,"Notices")):
            shutil.copytree(self.repo/path, self.app/name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_actual_source_membership(self):
        result = s.inspect(self.repo, self.app, "a"*40)
        self.assertEqual(result["memberCount"],11)
        self.assertTrue(result["originalLicenseExact"])
        self.assertTrue(result["threeLicenseExact"])
        self.assertTrue(result["appMembershipVerified"])
        self.assertFalse(result["noticeLicenseComplete"])
        self.assertFalse(result["releaseAccepted"])
        self.assertFalse(result["actualIPA"])
        self.assertFalse(result["offlineRuntimeAccepted"])
        self.assertFalse(s.inspect(self.repo)["appMembershipVerified"])

    def test_app_mutation_and_missing_member(self):
        p = self.app/"City"/"index.html"
        p.write_bytes(b"modified")
        with self.assertRaisesRegex(ValueError,"app byte mismatch"):
            s.inspect(self.repo,self.app)
        p.unlink()
        with self.assertRaisesRegex(ValueError,"member inventory mismatch"):
            s.inspect(self.repo,self.app)

    def test_extra_member_and_symlink(self):
        p = self.app/"Notices"/"extra.txt"
        p.write_bytes(b"extra")
        with self.assertRaisesRegex(ValueError,"member inventory mismatch"):
            s.inspect(self.repo,self.app)
        p.unlink()
        p = self.app/"Notices"/"Attribution.txt"
        p.unlink()
        p.symlink_to(self.repo/s.NOTICES/"Attribution.txt")
        with self.assertRaisesRegex(ValueError,"invalid regular file"):
            s.inspect(self.repo,self.app)

    def test_original_license_mismatch(self):
        (self.repo/s.NOTICES/"Slop-New-York-LICENSE.txt").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError,"original license bytes changed"):
            s.inspect(self.repo)

    def test_three_license_and_lock_provenance(self):
        path = self.repo/s.NOTICES/s.THREE_LICENSE
        original = path.read_bytes()
        path.write_bytes(original+b"\n")
        with self.assertRaisesRegex(ValueError,"Three.js r187 upstream license bytes changed"):
            s.inspect(self.repo)
        path.write_bytes(original)
        manifest(self.repo/"package-lock.json", {"packages":{"node_modules/three":{
            "version":"0.188.0","resolved":"https://registry.npmjs.org/three/-/three-0.187.0.tgz"}}})
        with self.assertRaisesRegex(ValueError,"Three.js lock provenance"):
            s.inspect(self.repo)

    def test_attribution_incomplete(self):
        (self.repo/s.NOTICES/"Attribution.txt").write_text("Slop New York")
        with self.assertRaisesRegex(ValueError,"missing attribution scope"):
            s.inspect(self.repo)

    def test_manifest_inconsistent_city(self):
        (self.repo/s.CITY/"index.html").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError,"manifest identity"):
            s.inspect(self.repo)

    def test_borough_duplicate_and_network_flag(self):
        path = self.repo/s.BOROUGHS/"manifest.json"
        data = json.loads(path.read_bytes())
        data["regions"].append(data["regions"][0])
        manifest(path,data)
        with self.assertRaisesRegex(ValueError,"region identity"):
            s.inspect(self.repo)
        data["regions"].pop()
        data["runtime"]["runtimeRequiresInternet"] = True
        manifest(path,data)
        with self.assertRaisesRegex(ValueError,"borough/legacy linkage"):
            s.inspect(self.repo)

    def test_duplicate_json_keys(self):
        path = self.repo/s.CITY/"manifest.json"
        path.write_text('{"schema":1,"schema":1}')
        with self.assertRaisesRegex(ValueError,"duplicate JSON key"):
            s.inspect(self.repo)

if __name__ == "__main__":
    unittest.main(verbosity=2)
