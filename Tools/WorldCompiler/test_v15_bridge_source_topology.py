#!/usr/bin/env python3
"""Geometry, source topology, measurement and actual retained-plan regressions."""
import argparse
import math
from pathlib import Path
import unittest
from types import SimpleNamespace
from unittest.mock import patch
from v15_bridge_civic_source import world_to_ll, geometry, rect, wkt
from v15_bridge_source_topology import (
    SRC, corridor_windows, rectangle, station_bounds, select_footprint, intake,
    retain_union, segment_cuts, line_inside_length, merge_parts, edge_from, Graph,
    node_key, level, qualified_bridge_edges, route_candidates, route_projections,
    nearest_route, height_intervals, associate_heights, collect_terminals,
    compile_one, project, digest_json, exact_profile_pieces, verify_profile_pieces, mobility_class,
)


def coord(x,z):return list(world_to_ll(x,z))
def polygon(rings):return {"type":"Polygon","coordinates":[[coord(*p) for p in r] for r in rings]}
def line(points):return {"type":"LineString","coordinates":[coord(*p) for p in points]}
def cartesian_polygon(rings):return [rings]

class Frame:
    def local(self,x,z):return x,z
    def world(self,s,l):return s,l

F=Frame(); SHAPE=cartesian_polygon([rect(0,-10,100,10)])

def center(i,a,b,levels=(14,14),name='Brooklyn Bridge',typ=3,width='30',**kwargs):
    r=dict(objectid=str(i),physicalid=str(i),the_geom=line([a,b]),full_street_name=name,
           rw_type=str(typ),from_level_code=str(levels[0]),to_level_code=str(levels[1]),
           streetwidth=width,trafdir='TW',nonped='N')
    r.update(kwargs); return r

def edge(i,a,b,levels=(14,14),name='Brooklyn Bridge',typ=3,**kwargs):
    e,r=edge_from(center(i,a,b,levels,name,typ,**kwargs),'brooklyn',SHAPE)
    assert r is None,r;return e

def structure(i='row-bridge',name='Brooklyn Bridge',rings=None):
    return {':id':i,'source_id':'1','feat_code':'2300','sub_code':'230000','name':name,
            'the_geom':polygon(rings or [rect(0,-10,100,10)])}

def road(i,box,typ='350000'):
    return {':id':i,'source_id':'0','feat_code':'3500','sub_code':typ,'the_geom':polygon([box])}

def spot(i,p,h,sub='300000'):
    return {':id':i,'source_id':'0','feat_code':'3000','sub_code':sub,'elevation':str(h),'the_geom':{'type':'Point','coordinates':coord(*p)}}

class Geometry(unittest.TestCase):
    def test_expanded_strips_cover_whole_footprint_and_true_ends(self):
        shape=cartesian_polygon([rect(-40,-200,1800,150)])
        strips,ends=corridor_windows(F,shape)
        self.assertEqual(len(strips),4)
        self.assertLess(strips[0][0],-40);self.assertGreater(strips[-1][1],1800)
        self.assertTrue(all(a[1]>=b[0] for a,b in zip(strips,strips[1:])))
        self.assertLess(ends['start'][0],-40);self.assertGreater(ends['end'][1],1800)
        self.assertTrue(all(s[2]<-200 and s[3]>150 for s in strips))
    def test_source_bounds_and_window_budgets(self):
        self.assertEqual(station_bounds(F,SHAPE),(0,100,-10,10))
        with self.assertRaises(ValueError):corridor_windows(F,cartesian_polygon([rect(0,0,10,2000)]))
        with self.assertRaises(ValueError):corridor_windows(F,cartesian_polygon([rect(0,0,6000,10)]))
        with self.assertRaises(ValueError):rectangle(F,0,0,0,10)
    def test_exact_crossing_polygon_and_hole(self):
        shape=cartesian_polygon([rect(0,-5,10,5),rect(4,-2,6,2)])
        self.assertAlmostEqual(line_inside_length([(-4,0),(14,0)],shape),8.)
        self.assertEqual(line_inside_length([(-1,-5),(11,-5)],shape),0.)
        self.assertAlmostEqual(line_inside_length([(2,3),(8,3)],shape),6.)
    def test_collinear_and_touching(self):
        self.assertEqual(segment_cuts((0,0),(10,0),(3,0),(8,0)),[.3,.8])
        self.assertEqual(segment_cuts((0,0),(10,0),(5,-2),(5,2)),[.5])
        self.assertEqual(segment_cuts((0,0),(10,0),(11,0),(12,0)),[])
    def test_same_structure_unique(self):
        i,p=select_footprint([structure()],'brooklyn');self.assertEqual(i,'row-bridge')
        self.assertAlmostEqual(station_bounds(F,p)[1],100.,places=6)
        with self.assertRaises(ValueError):select_footprint([structure(),structure('row-2')],'brooklyn')
        self.assertEqual(select_footprint([structure(),structure('row-2')],'brooklyn',expected_id='row-2')[0],'row-2')
    def test_multipart_no_guess(self):
        self.assertEqual(merge_parts([[(0,0),(1,0)],[(1,0),(2,0)]]),[(0,0),(1,0),(2,0)])
        self.assertIsNone(merge_parts([[(0,0),(1,0)],[(2,0),(1,0)]]))
        self.assertIsNone(merge_parts([[(0,0),(1,0)],[(1.1,0),(2,0)]]))
    def test_project_true_path_distance(self):
        d,s,p=project((12,4),[(0,0),(10,0),(10,10)])
        self.assertEqual((d,s,p),(2.,14.,(10.,4.)))

class Topology(unittest.TestCase):
    def test_endpoint_grade_codes_not_absolute_height(self):
        self.assertEqual(level('13'),13);self.assertEqual(level(26),26)
        for v in (0,99,-1,None,'','x',13.5):self.assertIsNone(level(v))
    def test_two_decks_do_not_connect_at_same_xy(self):
        edges=[edge(1,(0,0),(50,0),(14,14)),edge(2,(50,0),(100,0),(15,15))]
        g=Graph(edges);self.assertEqual(len(g.components({1,2})),2)
        self.assertIsNone(g.path(edges[0].nodes[0],edges[1].nodes[1],{1,2}))
        self.assertNotEqual(node_key((50,0),14),node_key((50,0),15))
    def test_actual_same_level_endpoint_connection(self):
        e1=edge(1,(0,0),(50,0));e2=edge(2,(50,0),(100,0))
        g=Graph([e1,e2]);path,dist=g.path(e1.nodes[0],e2.nodes[1],{1,2})
        self.assertEqual(path,[(1,True),(2,True)]);self.assertAlmostEqual(dist,100.,places=6)
        reversed_route,d=g.path(e2.nodes[1],e1.nodes[0],{1,2});self.assertEqual(reversed_route,[(2,False),(1,False)])
    def test_xy_crossing_does_not_create_node(self):
        g=Graph([edge(1,(0,0),(100,0)),edge(2,(50,-10),(50,10))])
        self.assertEqual(len(g.components({1,2})),2)
    def test_grade_transition_uses_actual_ramp_edge(self):
        a=edge(1,(0,0),(50,0));b=edge(2,(50,0),(70,0),(14,13),typ=9)
        c=edge(3,(70,0),(100,0),(13,13),typ=1,name='Street')
        g=Graph([a,b,c]);p,d=g.path(a.nodes[0],c.nodes[1],{1,2,3});self.assertEqual([i for i,_ in p],[1,2,3]);self.assertAlmostEqual(d,100.,places=6)
        self.assertIsNone(g.path(a.nodes[0],c.nodes[1],{1,3}))
    def test_unknown_nonphysical_and_wrong_name_held(self):
        for r in (center(1,(0,0),(10,0),(99,14)),center(2,(0,0),(10,0),typ=12)):
            self.assertIsNone(edge_from(r,'brooklyn',SHAPE)[0])
        e=edge(3,(0,0),(100,0),name='Other Highway');self.assertEqual(qualified_bridge_edges([e]),set())
    def test_route_preserves_actual_geometry_and_levels(self):
        es=[edge(1,(0,0),(50,3)),edge(2,(50,3),(100,0))];g=Graph(es)
        r=route_candidates(g,F,qualified_bridge_edges(es))[0]
        self.assertEqual(r['pathEdgeIDs'],[1,2]);self.assertGreater(r['lengthMeters'],100.)
        self.assertGreater(r['sourceLateralRange'][1],2.99)
        self.assertEqual(r['startNode'][2],14)
    def test_footprint_filter(self):
        outside=edge(1,(-50,0),(-20,0));inside=edge(2,(1,0),(99,0))
        self.assertEqual(qualified_bridge_edges([outside,inside]),{2})
    def test_competing_branches_hold_measured_points(self):
        a=edge(1,(0,0),(100,0));b=edge(2,(0,0),(100,0),(15,15))
        g=Graph([a,b]);r=route_candidates(g,F,{1,2});self.assertEqual(len(r),2)
        self.assertEqual(nearest_route((50,0),r,g)[1],'multiple-horizontal-routes')
        only=route_candidates(g,F,{1});self.assertEqual(nearest_route((50,0),only,g)[1],'competing-bridge-edge')
    def test_named_source_road_type_transition_keeps_real_bridge_alignment(self):
        a=edge(1,(1,0),(50,0));b=edge(2,(50,0),(99,0),typ=1);c=edge(3,(99,0),(120,0),typ=1)
        g=Graph([a,b,c]);ids=qualified_bridge_edges([a,b,c]);self.assertEqual(ids,{1,2})
        self.assertEqual(route_candidates(g,F,ids)[0]['pathEdgeIDs'],[1,2])
        self.assertEqual(b.road_type,1)
    def test_source_vehicle_and_nonvehicular_routes_are_separate(self):
        a=edge(1,(0,0),(50,0));b=edge(2,(50,0),(100,0),trafdir='NV',width='0');g=Graph([a,b])
        self.assertEqual(mobility_class(a),'vehicle');self.assertEqual(mobility_class(b),'nonvehicular')
        rs=route_candidates(g,F,{1},'vehicle')+route_candidates(g,F,{2},'nonvehicular')
        self.assertEqual([r['pathEdgeIDs'] for r in rs],[[1],[2]])
    def test_missing_width_does_not_imply_lane(self):
        e=edge(1,(0,0),(100,0),width='0');g=Graph([e]);r=route_candidates(g,F,{1})
        self.assertEqual(nearest_route((50,0),r,g)[1],'no-width-qualified-route')

class Heights(unittest.TestCase):
    @staticmethod
    def p(i,s,h):return dict(sourceID=f'row-{i}',station=s,heightNAVD88=h,xy=(s,0))
    def test_real_height_pieces_no_extrapolation(self):
        r=height_intervals([self.p(1,10,20),self.p(2,30,22),self.p(3,80,25)],{'lengthMeters':100})
        self.assertEqual(len(r['intervals']),2);self.assertEqual(r['measuredSpanMeters'],70.)
        self.assertEqual(r['leadingUnmeasuredMeters'],10.);self.assertEqual(r['trailingUnmeasuredMeters'],20.)
    def test_profile_follows_source_bends_and_retains_edge_boundaries(self):
        a=edge(1,(0,0),(30,4));b=edge(2,(30,4),(60,0));g=Graph([a,b]);route=route_candidates(g,F,{1,2})[0]
        interval={'stationRange':[5.,55.],'heightRangeNAVD88':[20.,25.]}
        pieces=exact_profile_pieces(route,interval);self.assertEqual(len(pieces),2)
        self.assertEqual(verify_profile_pieces(route,interval,pieces),4)
        self.assertAlmostEqual(pieces[0]['vertices'][-1][3],4.,places=6)
        pieces[0]['vertices'][-1][3]+=1
        with self.assertRaises(ValueError):verify_profile_pieces(route,interval,pieces)
    def test_profile_rejects_source_bend_removed(self):
        r=center(1,(0,0),(60,0));r['the_geom']=line([(0,0),(30,4),(60,0)])
        e,_=edge_from(r,'brooklyn',SHAPE);g=Graph([e]);route=route_candidates(g,F,{1})[0]
        interval={'stationRange':[5.,55.],'heightRangeNAVD88':[20.,25.]}
        pieces=exact_profile_pieces(route,interval);self.assertEqual(len(pieces[0]['vertices']),3)
        pieces[0]['vertices'].pop(1)
        with self.assertRaisesRegex(ValueError,'omitted source bend'):verify_profile_pieces(route,interval,pieces)
    def test_multiple_height_layers_and_missing_gap(self):
        r=height_intervals([self.p(1,10,20),self.p(2,20,30),self.p(3,95,33)],{'lengthMeters':100})
        self.assertEqual(len(r['intervals']),0);self.assertEqual(len(r['conflictingSourceIDs']),2)
        self.assertIn('unmeasured-gap',r['heldIntervals'][-1]['reasons'])
    def test_ambiguity_inside_interval_not_bridged(self):
        r=height_intervals([self.p(1,10,20),self.p(2,40,22)],{'lengthMeters':100},[{'sourceID':'amb','station':25}])
        self.assertEqual(r['measuredSpanMeters'],0);self.assertIn('rejected-observation-in-interval',r['heldIntervals'][0]['reasons'])
    def test_overlapping_structure_rejected(self):
        rs=[structure(),structure('row-other','Other Bridge')];sid,shape=select_footprint(rs,'brooklyn')
        e=edge(1,(0,0),(100,0));g=Graph([e]);r=route_candidates(g,F,{1})
        a,reject,blocked=associate_heights([spot('row-pt',(50,0),80,'300020')],rs,shape,sid,r,g)
        self.assertEqual(a,{});self.assertEqual(reject['multiple-or-unmatched-structures'],1)
        self.assertEqual(len(blocked[r[0]['id']]),1)
    def test_qualified_measurement_keeps_original_xy_and_source_id(self):
        rs=[structure()];sid,shape=select_footprint(rs,'brooklyn');g=Graph([edge(1,(0,0),(100,0))]);r=route_candidates(g,F,{1})
        a,reject,b=associate_heights([spot('row-pt',(50,1),100,'300020')],rs,shape,sid,r,g)
        sample=a[r[0]['id']][0];self.assertAlmostEqual(sample['heightNAVD88'],30.4800609601,places=7)
        self.assertAlmostEqual(sample['offsetMeters'],1.,places=6);self.assertEqual(sample['sourceID'],'row-pt')
        self.assertEqual(reject,{})
    def test_terminal_connection_requires_actual_level_and_polygon(self):
        es=[edge(1,(1,0),(50,0)),edge(2,(50,0),(80,0),(14,13),typ=9),edge(3,(80,0),(100,0),(13,13),typ=1,name='Street')]
        g=Graph(es);r=route_candidates(g,F,{1})[0]
        result=collect_terminals(g,r,{1,2,3},[road('row-road',rect(75,-5,105,5))],[],[],[spot('row-spot',(80,0),20)],[])
        row=result['end']['connections'][0];self.assertEqual(row['pathEdgeIDs'],[2]);self.assertEqual(row['node'][2],13)
        self.assertEqual(row['roadIDs'],['row-road']);self.assertEqual(len(row['nearbyAtGradeSpotPoints']),1)
        held=collect_terminals(g,r,{1,3},[road('row-road',rect(75,-5,105,5))],[],[],[],[])
        self.assertEqual(held['end']['connectionsFound'],0)

class Replay(unittest.TestCase):
    def test_union_deduplicates_identical_overlap_and_rejects_conflict(self):
        r=spot('row-1',(0,0),10,'300020');specs={'brooklyn--a':('deck','a'),'brooklyn--b':('deck','b')}
        receipt={'datasetID':'9uxf-ng6q','sourceRevision':1}
        with patch('v15_bridge_source_topology.verify_query',side_effect=[([r],receipt),([r],receipt)]):
            source,rs=retain_union(Path('.'),specs);self.assertEqual(len(source['brooklyn','deck']),1)
        with patch('v15_bridge_source_topology.verify_query',side_effect=[([r],receipt),([dict(r,elevation='11')],receipt)]):
            with self.assertRaisesRegex(ValueError,'rows disagree'):retain_union(Path('.'),specs)
        with patch('v15_bridge_source_topology.verify_query',side_effect=[([r],receipt),([r],dict(receipt,sourceRevision=2))]):
            with self.assertRaisesRegex(ValueError,'revision changed'):retain_union(Path('.'),specs)
    def test_additional_same_named_structure_retained_and_outside_window_held(self):
        shape=geometry(structure()['the_geom'],'polygon');frame=dict(landing=F,shape=shape,structureID='row-bridge',bounds=(0,100,-10,10),authoredLength=100,width=20,strips=[(-10,110,-20,20)],ends={})
        inside=structure('row-2',rings=[rect(40,-1,60,1)])
        rows={('brooklyn','structure'):[structure(),inside],('brooklyn','center'):[center(1,(1,0),(99,0))]}
        r=compile_one('brooklyn',frame,rows);self.assertTrue(r['additionalNamedStructures'][0]['fullyWithinPrimaryQuery'])
        rows['brooklyn','structure']=[structure(),structure('row-2',rings=[rect(120,-1,130,1)])]
        with self.assertRaisesRegex(ValueError,'outside retained query'):compile_one('brooklyn',frame,rows)
    def test_full_fixture_compile_preserves_edges_and_has_no_admission(self):
        shape=geometry(structure()['the_geom'],'polygon');frame=dict(landing=F,shape=shape,structureID='row-bridge',bounds=(0,100,-10,10),authoredLength=100,width=20,strips=[],ends={})
        rows={('brooklyn','structure'):[structure()],('brooklyn','center'):[center(1,(1,0),(99,0))],
              ('brooklyn','deck'):[spot('row-pt1',(20,0),40,'300020'),spot('row-pt2',(50,0),44,'300020')]}
        report=compile_one('brooklyn',frame,rows)
        self.assertEqual(report['graphEdgeCount'],1);self.assertEqual(len(report['routes']),1)
        self.assertAlmostEqual(report['routes'][0]['heightProfile']['measuredSpanMeters'],30.,places=6)
        self.assertIn('deck-level-elevation-not-certified',report['hold'])
        self.assertEqual(digest_json(report),digest_json(compile_one('brooklyn',frame,rows)))

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--bridge-root',type=Path);p.add_argument('--fit',type=Path);p.add_argument('--retained-root',type=Path);p.add_argument('--retained-report',type=Path);a=p.parse_args()
    if a.bridge_root:
        frames,specs=intake(a.bridge_root,a.fit,a.retained_root,a.retained_report)
        assert len(specs)==50 and len(frames['brooklyn']['strips'])==4 and len(frames['verrazzano']['strips'])==6
        assert frames['verrazzano']['bounds'][2]<-410 and frames['verrazzano']['bounds'][1]>3172
        print('EXACT R97 SOURCE TOPOLOGY PLAN: 50 bounded queries covering named polygons and real terminals')
    unittest.main(argv=[__file__],verbosity=2)
