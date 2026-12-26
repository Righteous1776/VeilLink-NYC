#!/usr/bin/env python3
"""Local fixture-only civic intake and exact hash/census replay negatives."""
import argparse
from dataclasses import replace
import json
from pathlib import Path
import tempfile
import unittest
from v15_bridge_civic_source import (
    DATASETS, world_to_ll, ll_to_world, geometry, polygon_contains,
    rect_polygon_intersection, rect, wkt, count_value, query_params, validate_rows,
    acquire_query, verify_query, named_bridge, queries, metadata_fingerprint,
    PAGE, SCHEMA,
)

def coord(x,z):return list(world_to_ll(x,z))
def ring(points):return [coord(*p) for p in points]
def polygon(rings):return {"type":"Polygon","coordinates":[ring(r) for r in rings]}
def encode(j):return json.dumps(j,separators=(",",":")).encode()
def row(ident,x=0,z=0):
    return dict({":id":f"row-{ident:08d}"},source_id=str(ident),feat_code="3000",sub_code="300020",elevation="45.25",
                the_geom={"type":"Point","coordinates":coord(x,z)})
def metadata(ds,revision=100):
    return dict(id=ds.id,name="fixture-only",rowsUpdatedAt=revision,
                columns=[dict(fieldName=k) for k in ds.fields])

class FixtureFetcher:
    def __init__(self,rows,change_count=False,change_revision=False):
        self.rows=rows;self.meta=0;self.count=0
        self.change_count=change_count;self.change_revision=change_revision
    def __call__(self,path,params):
        if path.startswith("/api/views/"):
            self.meta+=1
            return encode(metadata(DATASETS["elevation"],100+(self.meta-1 if self.change_revision else 0)))
        if params["$select"]=="count(*) as count":
            self.count+=1
            return encode([{"count":str(len(self.rows)+(self.count-1 if self.change_count else 0))}])
        offset=int(params["$offset"])
        return encode(self.rows[offset:offset+int(params["$limit"])])

class GeometryTests(unittest.TestCase):
    def test_affine_roundtrip(self):
        for p in [(0,0),(408.4,4975.9),(4085.869,15974.717),(-1000,1000)]:
            q=ll_to_world(*world_to_ll(*p))
            self.assertAlmostEqual(q[0],p[0],places=6)
            self.assertAlmostEqual(q[1],p[1],places=6)
    def test_holes_and_boundaries(self):
        p=geometry(polygon([rect(0,0,10,10),rect(3,3,7,7)]),"polygon")
        self.assertTrue(polygon_contains(p,(1,1)))
        self.assertFalse(polygon_contains(p,(5,5)))
        self.assertFalse(polygon_contains(p,(0,5)))
        self.assertFalse(polygon_contains(p,(3,5)))
    def test_polygon_overlap_without_interior_vertex(self):
        p=geometry(polygon([rect(-20,-1,20,1)]),"polygon")
        self.assertTrue(rect_polygon_intersection(p,rect(-1,-10,1,10)))
        self.assertFalse(rect_polygon_intersection(p,rect(-1,5,1,10)))
        hole=geometry(polygon([rect(-20,-20,20,20),rect(-10,-10,10,10)]),"polygon")
        self.assertFalse(rect_polygon_intersection(hole,rect(-2,-2,2,2)))
    def test_invalid_geometry(self):
        with self.assertRaises(ValueError):geometry({"type":"Point","coordinates":[0,0]},"point")
        with self.assertRaises(ValueError):geometry({"type":"Polygon","coordinates":[[coord(1,1),coord(2,2)]]},"polygon")
        with self.assertRaises(ValueError):geometry({"type":"LineString","coordinates":[coord(0,0)]},"line")
    def test_feature_coding_and_order(self):
        ds=DATASETS["elevation"]
        self.assertEqual(validate_rows([row(10),row(11)],ds,None),({"row-00000010","row-00000011"},2))
        with self.assertRaises(ValueError):validate_rows([row(10),row(10)],ds,None)
        r=row(10);r["sub_code"]=302000
        with self.assertRaises(ValueError):validate_rows([r],ds,None)
    def test_query_is_bounded_and_lon_lat_order(self):
        box=wkt(rect(0,0,64,64));ds=DATASETS["elevation"]
        p=query_params(ds,box)
        self.assertIn("intersects(the_geom, 'POLYGON",p["$where"])
        self.assertIn("sub_code in (300000,300020)",p["$where"])
        self.assertEqual(p["$limit"],str(PAGE))
        self.assertEqual(p["$order"],":id ASC")
        self.assertEqual(query_params(ds,box,count=True)["$select"],"count(*) as count")
    def test_bridge_name_association(self):
        self.assertTrue(named_bridge("Verrazano-Narrows Bridge","verrazzano"))
        self.assertTrue(named_bridge("Brooklyn Bridge","brooklyn"))
        self.assertFalse(named_bridge("Brooklyn Queens Expressway","brooklyn"))
        self.assertFalse(named_bridge(None,"brooklyn"))
    def test_publisher_id_is_not_unique(self):
        ds=DATASETS["elevation"];a,b=row(1),row(2);a["source_id"]=b["source_id"]="0"
        self.assertEqual(validate_rows([a,b],ds,None),({"row-00000001","row-00000002"},2))
        self.assertEqual(validate_rows([b,a],ds,None),({"row-00000001","row-00000002"},2))
        self.assertIn(":id,source_id,feat_code,sub_code",query_params(ds,wkt(rect(0,0,64,64)))["$select"])
    def test_roadbed_subcode(self):
        ds=DATASETS["roadbed"];r={":id":"row-a","source_id":"0","feat_code":"3500","sub_code":"350010","the_geom":polygon([rect(0,0,10,10)])}
        self.assertEqual(validate_rows([r],ds,None),({"row-a"},5))
    def test_count_cap(self):
        self.assertEqual(count_value(b'[{"count":"2500"}]'),2500)
        for value in (2501,-1,1.2):
            with self.assertRaises(ValueError):count_value(encode([{"count":value}]))
    def test_source_metadata_required_fields(self):
        ds=DATASETS["elevation"]
        j=metadata(ds);j["columns"].pop()
        with self.assertRaises(ValueError):metadata_fingerprint(encode(j),ds)

class ReplayTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name);self.key="fixture--elevation"
        self.box=wkt(rect(0,0,64,64));self.kind="elevation"
    def test_multipage_and_raw_hash(self):
        rows=[row(i+1) for i in range(251)]
        m=acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher(rows))
        actual,r=verify_query(self.root,self.key,self.kind,self.box)
        self.assertEqual(actual,rows);self.assertEqual(r["rows"],251)
        self.assertEqual(len(m["pages"]),2)
        p=self.root/self.key/"page-00250.json"
        p.write_bytes(p.read_bytes().replace(b"45.25",b"45.26"))
        with self.assertRaisesRegex(ValueError,"digest"):verify_query(self.root,self.key,self.kind,self.box)
    def test_zero_source_rows_are_recorded_not_coverage(self):
        m=acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher([]))
        self.assertEqual(m["rows"],0)
        self.assertEqual(verify_query(self.root,self.key,self.kind,self.box)[0],[])
    def test_count_drift_no_manifest(self):
        with self.assertRaisesRegex(ValueError,"count changed"):
            acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher([row(1)],change_count=True))
        self.assertFalse((self.root/self.key/"manifest.json").exists())
    def test_revision_drift_no_manifest(self):
        with self.assertRaisesRegex(ValueError,"revision changed"):
            acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher([row(1)],change_revision=True))
        self.assertFalse((self.root/self.key/"manifest.json").exists())
    def test_wrong_query_rejected(self):
        acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher([row(1)]))
        with self.assertRaisesRegex(ValueError,"manifest identity"):
            verify_query(self.root,self.key,self.kind,wkt(rect(1,1,64,64)))
    def test_explicit_dataset_contract_requires_exact_predicate(self):
        ds=replace(DATASETS['elevation'],where='sub_code in (300020)')
        m=acquire_query(self.root,self.key,'new-deck',self.box,FixtureFetcher([row(1)]),dataset=ds)
        self.assertEqual(m['queryContract']['page']['$where'],query_params(ds,self.box)['$where'])
        self.assertEqual(len(verify_query(self.root,self.key,'new-deck',self.box,dataset=ds)[0]),1)
        other=replace(ds,where='sub_code in (300000)')
        with self.assertRaisesRegex(ValueError,'explicit source query contract mismatch'):
            verify_query(self.root,self.key,'new-deck',self.box,dataset=other)
    def test_explicit_contract_missing_fails_closed(self):
        ds=replace(DATASETS['elevation'],where='sub_code in (300020)')
        m=acquire_query(self.root,self.key,'new-deck',self.box,FixtureFetcher([row(1)]),dataset=ds)
        del m['queryContract']
        (self.root/self.key/'manifest.json').write_bytes(encode(m))
        with self.assertRaisesRegex(ValueError,'explicit source query contract mismatch'):
            verify_query(self.root,self.key,'new-deck',self.box,dataset=ds)
    def test_duplicate_system_id_rejected(self):
        with self.assertRaisesRegex(ValueError,"unique"):
            acquire_query(self.root,self.key,self.kind,self.box,FixtureFetcher([row(1),row(1)]))

if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("--bridge-root",type=Path);a=p.parse_args()
    if a.bridge_root:
        _,_,q=queries(a.bridge_root)
        assert len(q)==20 and all(p.startswith("POLYGON") for k,p in q.values())
        print("EXACT CIVIC QUERY PLAN: 20 bounded queries, six official datasets")
    unittest.main(argv=[__file__],verbosity=2)
