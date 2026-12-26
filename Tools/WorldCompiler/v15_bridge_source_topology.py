#!/usr/bin/env python3
"""R98: source-bound, level-aware bridge alignment and road connection candidates.

The R97 straight axis and conditional NAVD88 fit remain untouched. This tool
recovers the *whole* named civic bridge footprint, not just the narrow authored
axis, and extracts actual CSCL geometry/topology with endpoint level codes.
Produced route and height records are build-time candidates, not runtime
collision, approved datum transform, or a claim of device gameplay.
"""
from __future__ import annotations

import argparse
from collections import defaultdict, Counter
from dataclasses import dataclass
import heapq
import json
import math
from pathlib import Path
import re
from typing import Iterable

from v15_bridge_civic_source import (
    DATASETS, Dataset, FT, geometry, integer, named_bridge, polygon_contains,
    query_params, row_id, segment_distance, segments_intersect, valid_number,
    verify_all, verify_query, acquire_query, queries, wkt, cross,
)
from v15_bridge_landing_source import pin_read, BRIDGE_PINS, sha, parse_json, need, out_json, canonical
from v15_regional_page_storage import bounded

SCHEMA = 'nyc-v15-bridge-source-topology.v1'
R97_CIVIC_REPORT = '25ff2fb54d428084d1e67c2ed4bb0f656599bd5d4076dc012e3cc944553f853d'
R97_FIT = '4d99450bcdb314a02ea282ac25fde32f6a60e39ca2204afef6687d033266a38f'
R97_CIVIC_ARTIFACT = 17883608719
R97_FIT_ARTIFACT = 17883681938
R97_CIVIC_ZIP = '05dce0b6e28f64bc30d6ba7ae1ee19af85c1b53439bf711d4a15a8671628bcb9'
RULES = 'https://data.cityofnewyork.us/api/views/exjm-f27b/files/cba8af99-6cd5-49fd-9019-b4a6c2d9dff7?download=true&filename=Centerline.pdf'
SLICE = 512.
PAD = 24.
TERMINAL = 128.
NODE_MM = 1000
MAX_QUERY_WIDTH = 1024.
MAX_STATION_EXTENT = 5000.
MAX_QUERY_COUNT = 64
MAX_EDGE_LENGTH = 5000.
MAX_GRAPH_EDGES = 10000
MAX_POINT_RECORDS = 15000
GRADE_LIMIT = .20
MAX_HEIGHT_GAP = 70.
HEIGHT_AMBIGUITY = .5
HEIGHT_STATION_TOL = 12.
XY_AMBIGUITY_METERS = 2.
# Source widths are in feet; source elevation specifically uses US survey ft.
# Do not interpret endpoint level codes as metres or deck labels.
SRC = {
    'deck': Dataset(DATASETS['elevation'].id, ':id', DATASETS['elevation'].fields, 'point', 'sub_code in (300020)'),
    'spot': Dataset(DATASETS['elevation'].id, ':id', DATASETS['elevation'].fields, 'point', 'sub_code in (300000)'),
    'structure': DATASETS['structure'],
    'roads': DATASETS['roadbed'],
    'walks': DATASETS['sidewalk'],
    'buildings': DATASETS['building'],
    'center': Dataset(DATASETS['centerline'].id, 'objectid', (
        'objectid', 'physicalid', 'the_geom', 'full_street_name', 'street_name',
        'rw_type', 'from_level_code', 'to_level_code', 'trafdir', 'nonped',
        'streetwidth', 'number_travel_lanes', 'segment_type', 'carto_display_level',
    ), 'line'),
}


def digest_json(value):
    return sha(canonical(value))


def ring_vertices(poly):
    return [p for rings in poly for ring in rings for p in ring[:-1]]


def station_bounds(landing, poly):
    points = [landing.local(*p) for p in ring_vertices(poly)]
    need(points, 'empty bridge footprint')
    s, l = zip(*points)
    return min(s), max(s), min(l), max(l)


def rectangle(landing, s0, s1, l0, l1):
    need(s0 < s1 and l0 < l1 and l1-l0 <= MAX_QUERY_WIDTH, 'bounded source window')
    return [landing.world(s,l) for s,l in ((s0,l0),(s1,l0),(s1,l1),(s0,l1),(s0,l0))]


def select_footprint(rows, name, expected_id=None):
    target = [r for r in rows if integer(r['feat_code']) == 2300 and named_bridge(r.get('name'),name)]
    if expected_id is not None:
        target=[r for r in target if row_id(r,SRC['structure'])==expected_id]
    need(len(target) == 1, 'named structure identity not unique')
    r=target[0]
    return row_id(r,SRC['structure']), geometry(r['the_geom'],'polygon')


def corridor_windows(landing, poly):
    """Deterministic overlapping station strips cover every vertex and edge.

    All strips share a conservative lateral envelope. The polygon is not
    simplified or clipped before query acquisition (only afterwards for
    geometric association). Bounds are rounded outwards, never inwards.
    """
    s0,s1,l0,l1=station_bounds(landing,poly)
    low=math.floor(s0-PAD); high=math.ceil(s1+PAD)
    left=math.floor(l0-PAD); right=math.ceil(l1+PAD)
    need(0<high-low<=MAX_STATION_EXTENT and 0<right-left<=MAX_QUERY_WIDTH,'bridge footprint extent')
    strips=[]
    for i in range(math.ceil((high-low)/SLICE)):
        a=low+i*SLICE; b=min(high,a+SLICE)
        strips.append((a-(1 if i else 0),b+(1 if b<high else 0),left,right))
    need(strips[0][0]<=s0 and strips[-1][1]>=s1 and all(a[1]>=b[0] for a,b in zip(strips,strips[1:])), 'corridor coverage gap')
    # Both official ends, rather than the synthetic R95 terminal. The lateral
    # window conservatively spans nearby vertices, including curved ramps.
    local=[landing.local(*p) for p in ring_vertices(poly)]
    ends={}
    for side,at in [('start',s0),('end',s1)]:
        nearby=[l for s,l in local if abs(s-at)<=TERMINAL]
        need(nearby,'terminal footprint')
        ends[side]=(math.floor(at-TERMINAL),math.ceil(at+TERMINAL),
                    math.floor(min(nearby)-2*PAD),math.ceil(max(nearby)+2*PAD))
        rectangle(landing,*ends[side])
    return strips,ends


def intake(bridge_root,fit_path,retained_root,retained_report):
    raw=bounded(Path(retained_report),8*1024*1024)
    need(sha(raw)==R97_CIVIC_REPORT,'exact R97 civic report pin')
    need(sha(bounded(Path(fit_path),4*1024*1024))==R97_FIT,'exact R97 fit-plan pin')
    replay=verify_all(bridge_root,fit_path,retained_root)
    need(digest_json(replay)==digest_json(parse_json(raw)), 'R97 raw/replay disagreement')
    plan,landings,old_queries=queries(bridge_root)
    frames={}; specs={}
    for p in plan['plan']:
        k=p['id']; l=landings[k+'-start']; key=k+'--structure'; kind,poly=old_queries[key]
        rows,receipt=verify_query(retained_root,key,kind,poly)
        sid,shape=select_footprint(rows,k)
        strips,ends=corridor_windows(l,shape)
        frames[k]=dict(landing=l,structureID=sid,shape=shape,bounds=station_bounds(l,shape),
                       strips=strips,ends=ends,authoredLength=p['candidateLength'],width=p['candidate']['width'],
                       structureReceipt=receipt)
        # The exact named polygon is available even when R97's query clipped
        # its neighbour/elevation coverage. Recapture complete associated
        # structure and centerline/bridge elevation at the expanded extent.
        for i,bounds in enumerate(strips):
            polygon=wkt(rectangle(l,*bounds))
            for typ in ('deck','structure','center'):
                specs[f'{k}--slice-{i:02}--{typ}']=(typ,polygon)
        for end,bounds in ends.items():
            polygon=wkt(rectangle(l,*bounds))
            for typ in ('spot','roads','walks','buildings','center'):
                specs[f'{k}--{end}--{typ}']=(typ,polygon)
    need(len(specs)<=MAX_QUERY_COUNT,'query count limit')
    return frames,specs


def retain_union(root,specs):
    """Exact row identity across overlapping query windows, not row counts
    added up blindly. If data change underneath us, hold the entire candidate.
    """
    union=defaultdict(dict); receipts={}; revisions=defaultdict(set)
    for key,(kind,poly) in specs.items():
        rows,r=verify_query(root,key,kind,poly,dataset=SRC[kind])
        receipts[key]=r; revisions[r['datasetID']].add(r['sourceRevision'])
        name=key.split('--')[0]
        for row in rows:
            if kind in ('deck','spot'):
                need(integer(row['sub_code'])==(300020 if kind=='deck' else 300000),'source subtype outside exact query')
            ident=row_id(row,SRC[kind]); old=union[name,kind].get(ident)
            if old is not None:
                need(digest_json(row)==digest_json(old),'overlapping source rows disagree')
            else:
                union[name,kind][ident]=row
    need(all(len(v)==1 for v in revisions.values()),'dataset revision changed across expanded windows')
    need(all(len(rows)<=MAX_POINT_RECORDS for rows in union.values()),'expanded source row budget')
    return {k:list(v.values()) for k,v in union.items()},receipts


def distance(a,b):
    return math.hypot(a[0]-b[0],a[1]-b[1])


def lerp(a,b,t):
    return (a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t)


def segment_cuts(a,b,c,d):
    """Parameters of intersections with one boundary segment, including
    coincident edges. The caller classifies open midpoint intervals; a road
    along a polygon/hole boundary is not counted as an interior road.
    """
    px,pz=b[0]-a[0],b[1]-a[1]; qx,qz=d[0]-c[0],d[1]-c[1]
    rx,rz=c[0]-a[0],c[1]-a[1]
    den=px*qz-pz*qx
    if abs(den)>1e-12:
        t=(rx*qz-rz*qx)/den; u=(rx*pz-rz*px)/den
        return [min(1.,max(0.,t))] if -1e-10<=t<=1+1e-10 and -1e-10<=u<=1+1e-10 else []
    if abs(rx*pz-rz*px)>1e-8:
        return []
    length=px*px+pz*pz
    if length<=1e-18:return []
    t0=(rx*px+rz*pz)/length; t1=((d[0]-a[0])*px+(d[1]-a[1])*pz)/length
    lo=max(0.,min(t0,t1)); hi=min(1.,max(t0,t1))
    return [lo,hi] if lo<=hi else []


def line_inside_length(line,poly):
    total=0.
    for a,b in zip(line,line[1:]):
        length=distance(a,b)
        if length<=1e-10:continue
        cuts={0.,1.}
        for rings in poly:
            for ring in rings:
                for c,d in zip(ring,ring[1:]): cuts.update(segment_cuts(a,b,c,d))
        cs=sorted(cuts)
        for lo,hi in zip(cs,cs[1:]):
            if hi-lo>1e-10 and polygon_contains(poly,lerp(a,b,(lo+hi)/2)):
                total+=(hi-lo)*length
    return total


def level(value):
    if value is None or value=='':return None
    try:v=integer(value)
    except (ValueError,TypeError):return None
    return v if 1<=v<=26 else None


def node_key(p,lev):
    need(lev is not None,'unknown endpoint level')
    return (round(p[0]*NODE_MM),round(p[1]*NODE_MM),lev)


def merge_parts(parts):
    """GeoJSON multipart segment with no gap and source direction retained.
    Never reverse/reorder components or infer a missing connector. A gap is
    intentionally retained as a rejected source edge with its row identity.
    """
    if not parts:return None
    result=list(parts[0])
    for other in parts[1:]:
        if result[-1]!=other[0]:return None
        result.extend(other[1:])
    return result


def source_name(row):
    s=str(row.get('full_street_name') or row.get('street_name') or '')
    s=re.sub(r'\bBRDG\b|\bBRG\b|\bBR\b','BRIDGE',s,flags=re.I)
    return s


def named_identity(row,name):
    return named_bridge(source_name(row),name)


@dataclass(frozen=True)
class Edge:
    id: int
    physical: int
    name: str
    road_type: int
    direction: str
    nonped: str
    width_ft: float|None
    levels: tuple[int,int]
    nodes: tuple[tuple[int,int,int],tuple[int,int,int]]
    points: tuple[tuple[float,float],...]
    length: float
    inside: float
    named: bool

    def json(self):
        return dict(id=self.id,physicalID=self.physical,name=self.name,roadType=self.road_type,
                    trafficDirection=self.direction,nonped=self.nonped,sourceStreetWidthFeet=self.width_ft,
                    endpointLevels=self.levels,nodes=self.nodes,points=self.points,length=self.length,
                    footprintInteriorMeters=self.inside,namedBridge=self.named)


def edge_from(row,name,shape):
    ident=integer(row['objectid'])
    a,b=level(row.get('from_level_code')),level(row.get('to_level_code'))
    if a is None or b is None:return None,'unknown-endpoint-level'
    typ=level(row.get('rw_type'))
    if typ not in (1,2,3,4,5,6,7,8,9,10,13):return None,'nonphysical-or-unknown-road-type'
    try:physical=integer(row['physicalid'])
    except (ValueError,KeyError,TypeError):return None,'missing-physical-id'
    parts=geometry(row['the_geom'],'line'); line=merge_parts(parts)
    if line is None:return None,'discontinuous-multipart-source'
    length=sum(distance(p,q) for p,q in zip(line,line[1:]))
    if not .01<=length<=MAX_EDGE_LENGTH:return None,'degenerate-or-overlong-source'
    na,nb=node_key(line[0],a),node_key(line[-1],b)
    if na==nb:return None,'source-self-loop-held'
    width=None
    if row.get('streetwidth') is not None:
        w=valid_number(row['streetwidth'])
        if 0<w<=300:width=w
    named=named_identity(row,name)
    # Real CSCL bridge alignments can change roadway classification to
    # street/highway on the approach. Include exact named inside-footprint
    # portions without relabelling their source road type.
    inside=line_inside_length(line,shape) if typ in (3,9) or (named and typ in (1,2)) else 0.
    return Edge(ident,physical,source_name(row),typ,str(row.get('trafdir') or ''),str(row.get('nonped') or ''),
                width,(a,b),(na,nb),tuple(line),length,inside,named),None


class Graph:
    def __init__(self,edges):
        need(len(edges)<=MAX_GRAPH_EDGES,'graph edge budget')
        self.edges={e.id:e for e in edges}
        need(len(self.edges)==len(edges),'duplicate source edge identity')
        self.adj=defaultdict(list); self.pos={}
        for e in edges:
            for n,p in zip(e.nodes,(e.points[0],e.points[-1])):
                if n in self.pos:need(distance(p,self.pos[n])<=.002,'node coordinate collision')
                else:self.pos[n]=p
                self.adj[n].append(e.id)
        for ids in self.adj.values():ids.sort()

    def other(self,eid,n):
        a,b=self.edges[eid].nodes
        if n==a:return b
        need(n==b,'graph adjacency')
        return a

    def components(self,allow):
        unseen=set(allow); comps=[]
        while unseen:
            start=min(unseen); unseen.remove(start); ids=[start]; nodes=set(self.edges[start].nodes); todo=list(nodes)
            while todo:
                n=todo.pop()
                for i in self.adj[n]:
                    if i not in unseen:continue
                    unseen.remove(i);ids.append(i)
                    other=self.other(i,n)
                    if other not in nodes:nodes.add(other);todo.append(other)
            comps.append((sorted(ids),sorted(nodes)))
        return comps

    def path(self,start,target,allowed):
        """Undirected physical connectivity only. Direction is retained from
        source but not silently interpreted as permission to drive the route.
        Deterministic Dijkstra; no shortcut at mid-segment crossings.
        """
        costs={start:0.}; prev={}; queue=[(0.,start)]
        while queue:
            d,n=heapq.heappop(queue)
            if d!=costs[n]:continue
            if n==target:break
            for eid in self.adj.get(n,()):
                if eid not in allowed:continue
                q=self.other(eid,n); dd=d+self.edges[eid].length
                if dd+1e-9<costs.get(q,math.inf):
                    costs[q]=dd;prev[q]=(n,eid);heapq.heappush(queue,(dd,q))
        if target not in costs:return None
        path=[];n=target
        while n!=start:
            p,eid=prev[n];path.append((eid,p==self.edges[eid].nodes[0]));n=p
        return list(reversed(path)),costs[target]

    def path_points(self,path):
        vertices=[];spans=[];s=0.
        for eid,forward in path:
            e=self.edges[eid]; pts=e.points if forward else tuple(reversed(e.points))
            if vertices:need(distance(vertices[-1],pts[0])<=.002,'unexpected source node gap')
            # The original source coordinates are retained in each span. No
            # synthetic tiny connector is emitted to fill quantization error.
            spans.append(dict(edgeID=eid,forward=forward,stationStart=s,stationEnd=s+e.length,points=pts))
            vertices.extend(pts);s+=e.length
        return spans,s


def project(point,line):
    best=(math.inf,0.,None);s=0.
    for a,b in zip(line,line[1:]):
        length=distance(a,b)
        if length<=1e-10:continue
        t=max(0.,min(1.,((point[0]-a[0])*(b[0]-a[0])+(point[1]-a[1])*(b[1]-a[1]))/length**2))
        q=lerp(a,b,t);d=distance(q,point)
        if d<best[0]:best=d,s+t*length,q
        s+=length
    return best


def mobility_class(edge):
    # Source NV means nonvehicular, not automatic pedestrian permission.
    # Keep separate topology even when source endpoint levels coincide.
    if edge.direction=='NV' or edge.road_type in (5,6,7):return 'nonvehicular'
    if edge.direction in ('FT','TF','TW'):return 'vehicle'
    return 'unknown'


def qualified_bridge_edges(edges):
    # Named official bridge/ramp, or high geometric interior coverage on a
    # bridge-classified edge. The second category is kept separate as weaker
    # evidence; an unrelated unnamed road crossing cannot enter by XY alone.
    return {e.id for e in edges if e.road_type in (1,2,3,9) and e.named and e.inside>=.5*e.length}


def route_candidates(graph,landing,allowed,mode='geometric'):
    out=[]
    for ids,nodes in graph.components(allowed):
        nodes.sort(key=lambda n:(landing.local(*graph.pos[n])[0],n))
        start,end=nodes[0],nodes[-1]
        lo=landing.local(*graph.pos[start])[0]; hi=landing.local(*graph.pos[end])[0]
        if hi-lo<1.:continue
        route=graph.path(start,end,set(ids));need(route is not None,'component path missing')
        path,length=route;spans,l=graph.path_points(path)
        need(abs(length-l)<1e-6,'path length replay')
        lateral=[landing.local(*p)[1] for span in spans for p in span['points']]
        out.append(dict(id=f'route-{min(ids)}',mode=mode,sourceEdgeIDs=ids,pathEdgeIDs=[i for i,_ in path],
                        startNode=start,endNode=end,sourceStationRange=[lo,hi],sourceLateralRange=[min(lateral),max(lateral)],
                        lengthMeters=l,spans=spans,branchesNotInPath=sorted(set(ids)-{i for i,_ in path}),
                        status='source-horizontal-level-topology-only'))
    return sorted(out,key=lambda r:(-r['lengthMeters'],r['id']))


def route_projections(point,routes,graph):
    candidates=[]
    for route in routes:
        best=None
        for span in route['spans']:
            edge=graph.edges[span['edgeID']]
            if edge.width_ft is None:continue
            # Only a geometric screen inside the actual documented street
            # half-width, not a physical lane or deck surface assertion.
            d,s,q=project(point,span['points'])
            if d<=edge.width_ft*FT/2 and (best is None or d<best[0]):
                best=(d,span['stationStart']+s,q,edge.id)
        if best is not None:candidates.append((best[0],route['id'],best[1],best[2],best[3]))
    return sorted(candidates,key=lambda a:(a[0],a[1]))


def nearest_route(point,routes,graph):
    candidates=route_projections(point,routes,graph)
    if not candidates:return None,'no-width-qualified-route'
    if len(candidates)>1 and candidates[1][0]-candidates[0][0]<=XY_AMBIGUITY_METERS:
        return None,'multiple-horizontal-routes'
    best=candidates[0]
    # Other bridge-classified edges (including unused route branches and
    # unnamed overlapping edges) cannot silently be assigned to one route.
    chosen=next(r for r in routes if r['id']==best[1]);chosen_ids=set(chosen['pathEdgeIDs'])
    for edge in graph.edges.values():
        if edge.id in chosen_ids or not (edge.road_type in (3,9) or (edge.named and edge.road_type in (1,2))) or edge.inside<.5*edge.length:continue
        d,_,_=project(point,edge.points)
        width=edge.width_ft*FT/2 if edge.width_ft else 12.
        if d<=width and d<=best[0]+XY_AMBIGUITY_METERS:return None,'competing-bridge-edge'
    return best,None


def exact_profile_pieces(route,interval):
    """Compile measured station interval into piecewise 3D *centerline*.

    Follow every original polyline segment in source order, rather than a
    straight chord between the measurement projections. Each source edge's
    piece has its own coordinates; quantized node joins never create filler.
    Height interpolation is valid only inside this measured station interval.
    The result is a held diagnostic candidate, never a rendered/collision mesh.
    """
    lo,hi=interval['stationRange'];y0,y1=interval['heightRangeNAVD88']
    need(0<=lo<hi<=route['lengthMeters']+1e-6,'profile interval extent')
    result=[];covered=0.
    for span in route['spans']:
        base=span['stationStart'];stop=span['stationEnd'];points=span['points']
        if stop<=lo or base>=hi:continue
        vertices=[];s=base
        for a,b in zip(points,points[1:]):
            length=distance(a,b)
            if length<=1e-10:continue
            end=s+length;clo=max(lo,s);chi=min(hi,end)
            if chi>clo+1e-10:
                for st in (clo,chi):
                    pt=lerp(a,b,(st-s)/length);y=y0+(y1-y0)*(st-lo)/(hi-lo)
                    row=[st,pt[0],y,pt[1]]
                    if not vertices or st>vertices[-1][0]+1e-9:vertices.append(row)
                covered+=chi-clo
            s=end
        need(abs(s-stop)<1e-6,'source span station replay')
        if vertices:
            need(len(vertices)>=2,'profile piece endpoints')
            result.append(dict(edgeID=span['edgeID'],vertices=vertices))
    need(abs(covered-(hi-lo))<1e-6,'profile lost source station coverage')
    need(abs(result[0]['vertices'][0][0]-lo)<1e-6 and abs(result[-1]['vertices'][-1][0]-hi)<1e-6,'profile interval endpoint replay')
    for a,b in zip(result,result[1:]):
        p,q=a['vertices'][-1],b['vertices'][0]
        need(abs(p[0]-q[0])<1e-6 and abs(p[2]-q[2])<1e-6 and distance((p[1],p[3]),(q[1],q[3]))<=.002,
             'profile source seam disagreement')
    return result


def verify_profile_pieces(route,interval,pieces):
    """Independent reconstruction checks segment endpoints, station order,
    width-free geometric parity and constant measured grade. Reject edited
    vertices and missing/broken pieces, including any unsupported chord.
    """
    lo,hi=interval['stationRange'];y0,y1=interval['heightRangeNAVD88']
    spans={s['edgeID']:s for s in route['spans']};cursor=lo;seen=set()
    for piece in pieces:
        eid=piece['edgeID'];need(eid in spans and eid not in seen,'profile duplicate/unknown edge');seen.add(eid)
        span=spans[eid];v=piece['vertices'];need(len(v)>=2,'profile piece vertex count')
        need(abs(v[0][0]-cursor)<1e-6 and abs(v[0][0]-max(lo,span['stationStart']))<1e-6 and abs(v[-1][0]-min(hi,span['stationEnd']))<1e-6,'profile station coverage')
        actual_vertices=[];s=span['stationStart']
        for a,b in zip(span['points'],span['points'][1:]):
            d=distance(a,b)
            if d<=1e-10:continue
            if v[0][0]+1e-7<s<v[-1][0]-1e-7:actual_vertices.append(s)
            s+=d
        for st in actual_vertices:need(any(abs(p[0]-st)<1e-6 for p in v),'profile omitted source bend')
        for row in v:
            st,x,y,z=row;need(all(math.isfinite(n) for n in row),'profile nonfinite')
            need(lo-1e-7<=st<=hi+1e-7 and abs(y-(y0+(y1-y0)*(st-lo)/(hi-lo)))<1e-7,'profile measured elevation mismatch')
            # Reconstruct directly from station, without nearest-point
            # matching, so a loop/crossing cannot certify a wrong segment.
            s=span['stationStart'];matched=False
            for a,b in zip(span['points'],span['points'][1:]):
                d=distance(a,b)
                if d<=1e-10:continue
                if s-1e-7<=st<=s+d+1e-7:
                    q=lerp(a,b,max(0.,min(1.,(st-s)/d)));matched=distance(q,(x,z))<1e-6
                    if matched:break
                s+=d
            need(matched,'profile point not on exact source segment')
        for a,b in zip(v,v[1:]):
            ds=b[0]-a[0];need(ds>0 and abs(abs(b[2]-a[2])/ds)<=GRADE_LIMIT+1e-7,'profile grade/order')
            need(abs(distance((a[1],a[3]),(b[1],b[3]))-ds)<1e-6,'profile chord differs from source path')
        cursor=v[-1][0]
    need(abs(cursor-hi)<1e-6,'profile missing tail')
    return sum(len(p['vertices']) for p in pieces)


def height_intervals(rows,route,blockers=()):
    """Measured points alone, no extrapolation past first/last sample.
    Conflicting nearby heights invalidate *both* observations. Accepted pairs
    are linear measurement candidates, not a paved surface or transformed Y.
    Never bridge a source route branch or a missing/ambiguous measurement.
    """
    rows=sorted(rows,key=lambda r:(r['station'],r['sourceID']))
    conflict=set()
    for i,p in enumerate(rows):
        for q in rows[i+1:]:
            if q['station']-p['station']>HEIGHT_STATION_TOL:break
            if abs(q['heightNAVD88']-p['heightNAVD88'])>HEIGHT_AMBIGUITY+GRADE_LIMIT*(q['station']-p['station']):
                conflict.update((p['sourceID'],q['sourceID']))
    segments=[];held=[]
    for a,b in zip(rows,rows[1:]):
        gap=b['station']-a['station']; reasons=[]
        if a['sourceID'] in conflict or b['sourceID'] in conflict:reasons.append('nearby-multiple-height-levels')
        if gap<.01:reasons.append('coincident-stations')
        if gap>MAX_HEIGHT_GAP:reasons.append('unmeasured-gap')
        if any(a['station']<=p['station']<=b['station'] for p in blockers):reasons.append('rejected-observation-in-interval')
        grade=None if gap<.01 else (b['heightNAVD88']-a['heightNAVD88'])/gap
        if grade is not None and abs(grade)>GRADE_LIMIT:reasons.append('grade-exceeds-budget')
        record=dict(fromID=a['sourceID'],toID=b['sourceID'],stationRange=[a['station'],b['station']],
                    heightRangeNAVD88=[a['heightNAVD88'],b['heightNAVD88']],grade=grade)
        if reasons:held.append(dict(record,reasons=reasons))
        else:
            pieces=exact_profile_pieces(route,record) if 'spans' in route else []
            vertices=verify_profile_pieces(route,record,pieces) if pieces else 0
            segments.append(dict(record,fromPoint=a['xy'],toPoint=b['xy'],sourceProfilePieces=pieces,profileVertexCount=vertices))
    return dict(samples=rows,rejectedNearbyObservations=list(blockers),conflictingSourceIDs=sorted(conflict),intervals=segments,heldIntervals=held,
                measuredSpanMeters=sum(r['stationRange'][1]-r['stationRange'][0] for r in segments),
                leadingUnmeasuredMeters=rows[0]['station'] if rows else route['lengthMeters'],
                trailingUnmeasuredMeters=route['lengthMeters']-rows[-1]['station'] if rows else route['lengthMeters'],
                status='conditional-measured-profile-not-deck-level-certification')


def associate_heights(rows,structure_rows,shape,sid,routes,graph):
    # Reject other structure polygons, including overlapping deck levels.
    polys=[(row_id(r,SRC['structure']),geometry(r['the_geom'],'polygon')) for r in structure_rows]
    assigned=defaultdict(list); blocked=defaultdict(list); rejected=Counter(); seen=set()
    for r in sorted(rows,key=lambda r:r[':id']):
        ident=row_id(r,SRC['deck']);need(ident not in seen,'duplicate deck row');seen.add(ident)
        if integer(r['sub_code'])!=300020:rejected['not-bridge-measurement']+=1;continue
        p=geometry(r['the_geom'],'point')
        if not polygon_contains(shape,p):rejected['outside-named-footprint']+=1;continue
        memberships=[i for i,poly in polys if polygon_contains(poly,p)]
        if set(memberships)!={sid}:
            best,reason=None,'multiple-or-unmatched-structures'
        else:
            best,reason=nearest_route(p,routes,graph)
        if reason:
            rejected[reason]+=1
            for _,rid,s,_,eid in route_projections(p,routes,graph):
                blocked[rid].append(dict(sourceID=ident,station=s,reason=reason,edgeID=eid))
            continue
        d,rid,s,q,eid=best
        assigned[rid].append(dict(sourceID=ident,publisherID=integer(r['source_id']),edgeID=eid,
                                  station=s,measurementXY=p,xy=q,offsetMeters=d,heightNAVD88=valid_number(r['elevation'])*FT))
    return assigned,rejected,blocked


def collect_terminals(graph,route,allowed,roads,walks,buildings,spot,structures):
    """Source graph connection from a bridge path end to an exact at-grade
    node. Road polygons, sidewalks, and buildings independently constrain the
    node; grade code 13 is relative local grade, not a terrain height.
    Search only actual source edges, within a bounded 256m path length.
    """
    road=[(row_id(r,SRC['roads']),geometry(r['the_geom'],'polygon')) for r in roads if integer(r['sub_code']) in (350000,350010)]
    walk=[(row_id(r,SRC['walks']),geometry(r['the_geom'],'polygon')) for r in walks]
    build=[(row_id(r,SRC['buildings']),geometry(r['the_geom'],'polygon')) for r in buildings]
    other_struct=[(row_id(r,SRC['structure']),geometry(r['the_geom'],'polygon')) for r in structures]
    spot_rows=[(row_id(r,SRC['spot']),geometry(r['the_geom'],'point'),valid_number(r['elevation'])*FT) for r in spot if integer(r['sub_code'])==300000]
    out={}
    allowed={i for i in allowed if graph.edges[i].road_type in (1,2,3,5,6,7,8,9,10,13) and (route.get('mode','geometric')=='geometric' or mobility_class(graph.edges[i])==route['mode'])}
    for side,key in [('start','startNode'),('end','endNode')]:
        start=route[key];todo=[(0.,start)];cost={start:0.};results=[];visited=0
        while todo:
            d,n=heapq.heappop(todo)
            if d!=cost[n] or d>256.:continue
            visited+=1;p=graph.pos[n]
            if n[2]==13:
                rids=[i for i,g in road if polygon_contains(g,p)];wids=[i for i,g in walk if polygon_contains(g,p)]
                conflicts=[i for i,g in build if polygon_contains(g,p)];overlaps=[i for i,g in other_struct if polygon_contains(g,p)]
                if rids or wids:
                    nearby=[]
                    for i,q,h in spot_rows:
                        if distance(p,q)>10.:continue
                        # At-grade sample is itself inside road and not inside
                        # any transportation structure or building footprint.
                        if not any(polygon_contains(g,q) for _,g in road):continue
                        if any(polygon_contains(g,q) for _,g in other_struct+build):continue
                        nearby.append(dict(id=i,xy=q,heightNAVD88=h,distanceMeters=distance(p,q)))
                    connection=graph.path(start,n,allowed)
                    need(connection is not None,'terminal path replay')
                    path,dl=connection;need(abs(d-dl)<1e-6,'terminal path cost')
                    results.append(dict(node=n,xy=p,pathMeters=d,pathEdgeIDs=[i for i,_ in path],roadIDs=rids,
                                        sidewalkIDs=wids,buildingConflicts=conflicts,structureOverlaps=overlaps,
                                        nearbyAtGradeSpotPoints=sorted(nearby,key=lambda x:(x['distanceMeters'],x['id'])),
                                        screening='held-overlap' if conflicts or overlaps else 'horizontal-source-match'))
            for eid in graph.adj.get(n,()):
                if eid not in allowed:continue
                e=graph.edges[eid]
                if e.road_type not in (1,2,3,5,6,7,8,9,10,13):continue
                q=graph.other(eid,n);dd=d+e.length
                if dd<=256. and dd+1e-9<cost.get(q,math.inf):cost[q]=dd;heapq.heappush(todo,(dd,q))
        out[side]=dict(visitedNodes=visited,connections=sorted(results,key=lambda r:(r['pathMeters'],r['node']))[:12],
                       connectionsFound=len(results),status='topological-only-not-runtime-transfer')
    return out


def compile_one(name,frame,source):
    l=frame['landing'];shape=frame['shape'];sid=frame['structureID']
    structure=source.get((name,'structure'),[])
    # The source row from the original narrow window must still match the
    # expanded source. If the polygon changed, reacquire and construct a new
    # query plan rather than silently mixing revisions/footprints.
    new_sid,new_shape=select_footprint(structure,name,expected_id=sid)
    need(new_sid==sid and new_shape==shape,'named structure changed since R97')
    # Additional same-name structures are *distinct* source rows, not an
    # excuse to union levels. Record their coverage against the actual query
    # envelope and retain them in overlap exclusion. No fresh acquisition is
    # needed for a wholly covered auxiliary footprint.
    additional=[]
    for row in structure:
        ident=row_id(row,SRC['structure'])
        if ident==sid or integer(row['feat_code'])!=2300 or not named_bridge(row.get('name'),name):continue
        bounds=station_bounds(l,geometry(row['the_geom'],'polygon')); strips=frame['strips']
        covered=bool(strips and strips[0][0]<=bounds[0] and strips[-1][1]>=bounds[1] and all(a[2]<=bounds[2] and a[3]>=bounds[3] for a in strips))
        additional.append(dict(structureID=ident,bounds=bounds,fullyWithinPrimaryQuery=covered,admission='separate-overlap-blocker'))
    need(all(r['fullyWithinPrimaryQuery'] for r in additional),'additional named structure extends outside retained query')
    input_rows=source.get((name,'center'),[])
    edges=[];rejected=[]
    for row in sorted(input_rows,key=lambda r:integer(r['objectid'])):
        e,reason=edge_from(row,name,shape)
        if e is None:rejected.append(dict(id=integer(row['objectid']),reason=reason))
        else:edges.append(e)
    graph=Graph(edges)
    allowed=qualified_bridge_edges(edges)
    routes=[]
    for mode in ('vehicle','nonvehicular'):
        mode_ids={i for i in allowed if mobility_class(graph.edges[i])==mode}
        routes.extend(route_candidates(graph,l,mode_ids,mode))
    routes.sort(key=lambda r:(r['mode'],-r['lengthMeters'],r['id']))
    assigned,height_reject,blocked=associate_heights(source.get((name,'deck'),[]),structure,shape,sid,routes,graph)
    road=source.get((name,'roads'),[]);walk=source.get((name,'walks'),[])
    buildings=source.get((name,'buildings'),[]);spot=source.get((name,'spot'),[])
    for route in routes:
        route['heightProfile']=height_intervals(assigned.get(route['id'],[]),route,blocked.get(route['id'],[]))
        route['terminalConnections']=collect_terminals(graph,route,set(graph.edges),road,walk,buildings,spot,structure)
    return dict(structureID=sid,additionalNamedStructures=additional,fullSourceBoundsStationLateral=frame['bounds'],authoredLength=frame['authoredLength'],
                authoredWidth=frame['width'],queryStrips=frame['strips'],terminalWindows=frame['ends'],
                sourceEdgeCount=len(input_rows),graphEdgeCount=len(edges),graphNodeCount=len(graph.pos),
                rejectedEdges=rejected,graphEdges=[e.json() for e in edges],
                namedBridgeEdgeIDs=sorted(allowed),unnamedBridgeInteriorEdgeIDs=sorted(e.id for e in edges if e.road_type==3 and not e.named and e.inside>=.8*e.length),
                measuredDeckRows=len(source.get((name,'deck'),[])),heightRejectReasons=dict(height_reject),
                routes=routes,hold=['geometry-source-route-not-rendered','no-absolute-vertical-datum-for-authored-world',
                                   'deck-level-elevation-not-certified','road-footings-and-pedestrian-ownership-not-qualified'])


def verify_compile(bridge_root,fit,retained_root,retained_report,root):
    frames,specs=intake(bridge_root,fit,retained_root,retained_report)
    source,receipts=retain_union(root,specs)
    reports={k:compile_one(k,frame,source) for k,frame in frames.items()}
    return dict(schema=SCHEMA,admission='held-not-runtime-authority',sourceRules=RULES,
                civicArtifact=R97_CIVIC_ARTIFACT,civicReportSHA256=R97_CIVIC_REPORT,fitArtifact=R97_FIT_ARTIFACT,
                fitPlanSHA256=R97_FIT,queryCount=len(specs),receipts=receipts,
                uniqueRowsByBridgeAndKind={f'{k[0]}--{k[1]}':len(v) for k,v in sorted(source.items())},bridges=reports)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ('bridge_root','fit','retained_root','retained_report','root','out'):p.add_argument(arg,type=Path)
    p.add_argument('--acquire',action='store_true');p.add_argument('--plan-only',action='store_true');a=p.parse_args()
    frames,specs=intake(a.bridge_root,a.fit,a.retained_root,a.retained_report)
    if a.plan_only:
        out_json(a.out,dict(schema=SCHEMA,queries={k:dict(kind=v[0],polygon=v[1]) for k,v in specs.items()},
                            bridges={k:dict(bounds=f['bounds'],strips=f['strips'],ends=f['ends']) for k,f in frames.items()}));return
    if a.acquire:
        a.root.mkdir(parents=True,exist_ok=True);failures=[]
        for key,(kind,poly) in specs.items():
            try:
                m=acquire_query(a.root,key,kind,poly,dataset=SRC[kind]);print('R98_SOURCE',key,m['rows'],flush=True)
            except Exception as e:
                print('R98_SOURCE_HELD',key,type(e).__name__,str(e),flush=True);failures.append(key)
        need(not failures,'incomplete expanded source: '+','.join(failures))
    report=verify_compile(a.bridge_root,a.fit,a.retained_root,a.retained_report,a.root);out_json(a.out,report)
    print('R98_SOURCE_REPLAY',report['queryCount'],'queries',sum(report['uniqueRowsByBridgeAndKind'].values()),'unique per bridge/kind rows')
    for k,b in report['bridges'].items():print('R98_TOPOLOGY',k,b['graphEdgeCount'],'edges',len(b['routes']),'route candidates',flush=True)


if __name__=='__main__':main()
