#!/usr/bin/env python3
"""Geometry and fail-closed source replay tests, plus optional exact artifacts."""
import argparse
import copy
import json
import math
from pathlib import Path
import struct
import tempfile
import unittest

from v15_bridge_landing_source import (
    BRIDGE_PINS, SOURCE_PINS, IDS, CANDIDATE, Landing, Survey, StaticSource,
    clip_corridor, projected_height, projected_point_in_convex, box_polygon,
    obstruction_record, load_landings, report, canonical, sha, pinned_chunks, nearest_on_line,
    survey_report, datum_pair_screen, survey_set_report, verify_retained_survey,
)
from pack_v15_elevation import HEADER, MISSING

def test_landing():
    return Landing("fixture",(32.,32.),(1.,0.),12.,32.,((0.,0.),(16.,2.),(32.,5.)))

def write_json(path,value):
    path.write_bytes(canonical(value)+b"\n")

def make_survey(root,landing,missing=None):
    # A deliberately nonflat centimetre lattice with real shared nodes,
    # expressed in the same format as NOAA intake. Never a real source claim.
    x,z,nx,nz=landing.window
    xx,zz=x*64,z*64
    def value(a,b):
        return MISSING if (a,b)==missing else 100+2*(a-xx)+3*(b-zz)
    rows=[];binary=bytearray()
    cat={"features":[{"id":"fixture","assets":{"data":{"href":
        "https://noaa-nos-coastal-lidar-pds.s3.amazonaws.com/dem/NYC_topobathy_BE_DEM_2017_9307/be_NYC_001.tif"}}}]}
    catraw=canonical(cat)
    all_values=[value(a,b) for b in range(zz,zz+nz*64+1) for a in range(xx,xx+nx*64+1)]
    valid=[v for v in all_values if v!=MISSING]
    sr=dict(worldCells=list(landing.window),spacing=1,verticalDatum="NAVD88",horizontalEPSG=6539,
            sourceUnits="us-ft",status="candidate-not-approved-for-world-activation",
            catalogSHA256=sha(catraw),windows=[dict(id="fixture",url=cat["features"][0]["assets"]["data"]["href"],
                window=[0,0,32,32],transform=[1,0,0,0,-1,0],windowSamplesSHA256="a"*64)],
            mosaicSamplesSHA256=sha(struct.pack("<"+"i"*len(all_values),*all_values)),
            validNodes=len(valid),totalNodes=len(all_values),minimumMeters=min(valid)/100,maximumMeters=max(valid)/100)
    source_digest=sha(canonical(sr))
    for i in range(x,x+nx):
        for j in range(z,z+nz):
            values=[value(i*64+a,j*64+b) for b in range(65) for a in range(65)]
            raw=HEADER.pack(b"NYCELEV1",i,j,1,65)+struct.pack("<4225i",*values)
            rows.append(dict(x=i,z=j,offset=len(binary),length=len(raw),sha256=sha(raw),
                             sourceSHA256=source_digest,source="NOAA-9307-window-manifest"))
            binary+=raw
    idx=dict(format="NYCELEV-PACK1",spacing=1,verticalDatum="NAVD88",byteCount=len(binary),tiles=rows)
    root.mkdir()
    (root/"catalog.json").write_bytes(catraw)
    (root/"height.bin").write_bytes(binary)
    write_json(root/"source-receipt.json",sr)
    write_json(root/"index.json",idx)
    return idx,sr

class GeometryTests(unittest.TestCase):
    def test_frame_and_signed_window(self):
        for direction in ((1.,0.),(0.,-1.),(-.6,.8)):
            l=Landing("fixture",(-64.1,-64.1),direction,26.,300.,((0.,0.),(300.,50.)))
            for a,b in ((-32.,-13.),(13.,5.),(300.,13.)):
                self.assertAlmostEqual(l.local(*l.world(a,b))[0],a)
                self.assertAlmostEqual(l.local(*l.world(a,b))[1],b)
            x,z,nx,nz=l.window
            self.assertLessEqual(nx*nz,128)
            self.assertLess(x,0)
            self.assertEqual(len(l.cells()),nx*nz)
    def test_window_budget(self):
        l=Landing("bad",(0.,0.),(.6,.8),5000.,6000.,((0.,0.),(6000.,5.)))
        with self.assertRaisesRegex(ValueError,"budget"): _=l.window
    def test_piecewise_exact_height(self):
        l=test_landing()
        self.assertIsNone(l.height(-1))
        self.assertIsNone(l.height(32.1))
        self.assertEqual(l.height(0),0)
        self.assertAlmostEqual(l.height(8),1)
        self.assertAlmostEqual(l.height(24),3.5)
        self.assertEqual(l.height(32),5)
    def test_polygon_crossing_even_no_vertex_inside(self):
        l=test_landing()
        poly=[(-40.,-1.),(40.,-1.),(40.,1.),(-40.,1.)]
        result=clip_corridor(poly,l)
        self.assertEqual(len(result),4)
        self.assertAlmostEqual(min(q[0] for q in result),-32)
        self.assertAlmostEqual(max(q[0] for q in result),32)
        self.assertTrue(projected_point_in_convex(result,0.,0.))
        self.assertFalse(projected_point_in_convex(result,0.,2.))
        self.assertFalse(projected_point_in_convex([(0,0),(1,0),(2,0)],1,0))
    def test_clip_disjoint(self):
        self.assertEqual(clip_corridor([(-40.,10.),(40.,10.),(40.,12.)],test_landing()),[])
    def test_triangle_projection(self):
        t=[(0.,0.,0.),(4.,0.,4.),(0.,4.,8.)]
        self.assertAlmostEqual(projected_height(t,1,1),3)
        self.assertIsNone(projected_height(t,3,3))
        self.assertEqual(projected_height(t,0,4),8)
        self.assertIsNone(projected_height([(0,0,1),(0,0,2),(0,1,3)],0,0))
    def test_rotated_box_uses_native_y_rotation(self):
        points=box_polygon(10,20,10,2,math.pi/2)
        self.assertAlmostEqual(max(x for x,z in points)-min(x for x,z in points),2)
        self.assertAlmostEqual(max(z for x,z in points)-min(z for x,z in points),10)
    def test_obstruction_vertical_envelope(self):
        l=test_landing()
        p=[(10.,-1.),(12.,-1.),(12.,1.),(10.,1.)]
        self.assertTrue(obstruction_record(l,("building",1,p,1.,10.))["deckEnvelopePotential"])
        self.assertFalse(obstruction_record(l,("building",1,p,20.,30.))["deckEnvelopePotential"])
        p=[(-10.,-1.),(-8.,-1.),(-8.,1.),(-10.,1.)]
        a=obstruction_record(l,("fixture",2,p,0.,1.))
        self.assertTrue(a["outsideLandingPotential"])
        self.assertFalse(a["deckEnvelopePotential"])
    def test_nearest_line_projection_and_endpoints(self):
        self.assertEqual(nearest_on_line((-5.,4.),(5.,4.)),(4.,(0.,4.),1.))
        self.assertEqual(nearest_on_line((3.,0.),(3.,4.)),(3.,(3.,0.),0.))
        self.assertIsNone(nearest_on_line((1.,1.),(1.,1.)))
        self.assertAlmostEqual(nearest_on_line((3.,4.),(10.,10.))[0],5.)
    def test_pack_span_rejected(self):
        raw=bytes(48)
        idx=dict(schema="fixture",cellMeters=64,recordBytes=48,bytes=48,fragments=1,
                 binarySHA256=sha(raw),chunks=[dict(x=0,z=0,count=1,offset=0,bytes=48)])
        self.assertEqual(len(pinned_chunks(idx,raw,"fixture")),1)
        for field,value in (("offset",1),("count",2),("bytes",47),("x",float("nan"))):
            mutated=copy.deepcopy(idx);mutated["chunks"][0][field]=value
            with self.assertRaises(ValueError): pinned_chunks(mutated,raw,"fixture")
        with self.assertRaises(ValueError):pinned_chunks(idx,b"x"+raw[1:],"fixture")

class SurveyTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)/"terrain"
        self.l=test_landing()
        self.idx,self.sr=make_survey(self.root,self.l)
    def test_shared_mosaic_and_plane(self):
        survey=Survey(self.root,self.l)
        xx,zz=(v*64 for v in self.l.window[:2])
        for x,z in ((32.25,32.75),(64.01,32.99),(63.99,32.01)):
            self.assertAlmostEqual(survey.height(x,z),(100+2*(x-xx)+3*(z-zz))/100)
        self.assertEqual(survey.summary["validNodes"],self.sr["totalNodes"])
    def test_terminal_probes_are_unique(self):
        s=survey_report(Survey(self.root,self.l),self.l)
        self.assertEqual(s["endpointProbes"],5)
        self.assertEqual(s["endpointValid"],5)
        self.assertEqual(s["endpointDistinctAdditionalProbes"],2)
        self.assertEqual(s["probes"],s["ribbonProbes"]+2)
        self.assertEqual(s["probes"],len({(r["station"],r["lateral"]) for r in s["probeRows"]}))
        self.assertEqual(sum("endpoint" in r["roles"] for r in s["probeRows"]),5)
        self.assertEqual(sum(len(r["roles"])==2 for r in s["probeRows"]),3)
    def test_constant_translation_bound_and_missing_endpoint(self):
        a=dict(endpointValid=5,endpointCenterNAVD88=4.,endpointRawDifferenceRange=[-5.,-3.])
        b=dict(endpointValid=5,endpointCenterNAVD88=24.,endpointRawDifferenceRange=[-27.,-23.])
        m=datum_pair_screen(a,b)
        self.assertEqual(m["centerHeightDifferenceMeters"],20.)
        self.assertEqual(m["minimumResidualCenterlineOnlyMeters"],10.)
        self.assertEqual(m["bestConstantTranslationMaxResidualMeters"],12.)
        self.assertEqual(m["requiredRawOffsetsRange"],[3.,27.])
        b["endpointValid"]=4
        self.assertEqual(datum_pair_screen(a,b)["status"],"held-incomplete-endpoint-measurements")
    def test_wrong_landing(self):
        other=Landing("bad",(1024.,1024.),(1.,0.),12.,32.,((0.,0.),(32.,5.)))
        with self.assertRaisesRegex(ValueError,"receipt identity"): Survey(self.root,other)
    def test_corrupt_tile(self):
        data=bytearray((self.root/"height.bin").read_bytes());data[100]^=1
        (self.root/"height.bin").write_bytes(data)
        with self.assertRaisesRegex(ValueError,"integrity"):Survey(self.root,self.l)
    def test_rehashed_shared_node_still_rejected(self):
        data=bytearray((self.root/"height.bin").read_bytes())
        first=self.idx["tiles"][0]; offset=first["offset"]+24+64*4
        struct.pack_into("<i",data,offset,9876)
        first["sha256"]=sha(data[:first["length"]])
        (self.root/"height.bin").write_bytes(data);write_json(self.root/"index.json",self.idx)
        with self.assertRaisesRegex(ValueError,"shared node mismatch"):Survey(self.root,self.l)
    def test_mosaic_not_merely_per_tile_hash(self):
        data=bytearray((self.root/"height.bin").read_bytes());struct.pack_into("<i",data,24+4*66,9876)
        first=self.idx["tiles"][0];first["sha256"]=sha(data[:first["length"]])
        (self.root/"height.bin").write_bytes(data);write_json(self.root/"index.json",self.idx)
        with self.assertRaisesRegex(ValueError,"mosaic exact replay"):Survey(self.root,self.l)
    def test_catalog_tamper(self):
        (self.root/"catalog.json").write_bytes(b"{}")
        with self.assertRaisesRegex(ValueError,"digest"):Survey(self.root,self.l)
    def test_nodata_fourth_corner_blocks_both_triangles(self):
        root=Path(self.tmp.name)/"missing";make_survey(root,self.l,(33,32))
        s=Survey(root,self.l)
        self.assertIsNone(s.height(32.1,32.9))
        self.assertIsNone(s.height(32.9,32.1))
        self.assertIsNotNone(s.height(34.2,32.1))
        self.assertEqual(s.summary["nodes"]-s.summary["validNodes"],1)
    def test_truncated_index(self):
        self.idx["tiles"].pop();write_json(self.root/"index.json",self.idx)
        with self.assertRaisesRegex(ValueError,"span census"):Survey(self.root,self.l)
    def test_source_receipt_wrong_join(self):
        self.sr["sourceUnits"]="m";write_json(self.root/"source-receipt.json",self.sr)
        with self.assertRaisesRegex(ValueError,"receipt identity"):Survey(self.root,self.l)

def exact_regression(bridge_root,static_root):
    landings=load_landings(bridge_root)
    assert tuple(landings)==IDS
    src=StaticSource(static_root)
    rows=[report(landings[k],src) for k in IDS]
    assert [r["worldCells"] for r in rows]==[[5,77,3,2],[27,83,6,3],[32,277,5,5],[60,248,5,6]]
    assert sum(r["cells"] for r in rows)==79 and all(r["regionalOverlapCells"]==0 for r in rows)
    assert [r["static"]["roadProbeHits"] for r in rows]==[25,0,0,0]
    assert [r["static"]["sidewalkProbeHits"] for r in rows]==[0,0,0,0]
    assert [r["static"]["sourceStaticCells"] for r in rows]==[6,0,0,0]
    assert rows[0]["static"]["classifiedFaces"]=={"curb":24,"road-surface":4,"sidewalk":26}
    assert [r["static"]["geographicRoadLines"]["distinctRoadSources"] for r in rows]==[22,0,0,0]
    nearest=rows[0]["static"]["geographicRoadLines"]["nearest"][0]
    assert nearest["name"]=="3093:CENTRE ST" and abs(nearest["distanceMeters"]-24.43)<.01
    assert rows[0]["static"]["possibleDeckObstructions"]==1
    assert rows[0]["static"]["overlapObjects"][0]["id"]==1687
    assert all(r["admission"]=="held-not-runtime-authority" and
               "survey-not-acquired" in r["blockers"] for r in rows)
    # Exercise exact source pin rejection without copying the original 80 MB.
    with tempfile.TemporaryDirectory() as tmp:
        root=Path(tmp)
        for name in BRIDGE_PINS:
            (root/name).write_bytes((Path(bridge_root)/name).read_bytes())
        raw=(root/"bridge-repair-plan.json").read_bytes()
        (root/"bridge-repair-plan.json").write_bytes(raw+b" ")
        try:load_landings(root)
        except ValueError:pass
        else:raise AssertionError("modified candidate accepted")
    print("EXACT BRIDGE LANDING SOURCE: 79 scoped cells, 0 existing regional overlap, "
          "25/100 exterior road probes, 0/100 sidewalk, 1 potential source obstacle; held")

def exact_survey_regression(bridge_root,static_root,survey_root):
    landings=load_landings(bridge_root)
    src=StaticSource(static_root)
    r=survey_set_report(landings,src,survey_root)
    assert r["totalRequestedCells"]==79 and r["totalMeasuredNodes"]==r["totalSurveyNodes"]==325828
    assert r["totalUniqueProbes"]==3734 and r["totalMissingProbes"]==0
    assert [p["survey"]["endpointValid"] for p in r["landings"]]==[5]*4
    assert [p["survey"]["probes"] for p in r["landings"]]==[233,1055,1223,1223]
    assert abs(r["bridgeDatumScreens"]["verrazzano"]["centerHeightDifferenceMeters"]-21.03686)<1e-5
    assert abs(r["bridgeDatumScreens"]["verrazzano"]["bestConstantTranslationMaxResidualMeters"]-11.505059)<1e-5
    assert abs(r["bridgeDatumScreens"]["brooklyn"]["bestConstantTranslationMaxResidualMeters"]-2.996753)<1e-5
    first=landings["brooklyn-start"];survey=Survey(survey_root/first.name/"Elevation",first)
    survey.summary["mosaicSHA256"]="0"*64
    try:verify_retained_survey(survey,first)
    except ValueError:pass
    else:raise AssertionError("retained survey identity mismatch accepted")
    print("EXACT SURVEY: 325828/325828 measured nodes, 3734 unique probes, 20/20 endpoints, held")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--bridge-root",type=Path)
    parser.add_argument("--static-root",type=Path)
    parser.add_argument("--survey-root",type=Path)
    args=parser.parse_args()
    if args.bridge_root or args.static_root:
        assert args.bridge_root and args.static_root
        exact_regression(args.bridge_root,args.static_root)
    if args.survey_root:
        assert args.bridge_root and args.static_root
        exact_survey_regression(args.bridge_root,args.static_root,args.survey_root)
    unittest.main(argv=[__file__],verbosity=2)
