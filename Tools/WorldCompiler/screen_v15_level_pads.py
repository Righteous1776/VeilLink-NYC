"""Audit horizontal building pad candidates against existing city surfaces.
Generate candidate clipped survey terrain only for unconflicted footprints.
Preserve original DEM, source geometry and world IDs. No runtime activation.
"""
import argparse,json,math,struct,os,tempfile
from collections import defaultdict
from pathlib import Path
from pack_v15_elevation import sha
from align_v15_massing import load_pilot,f32
from shapely.geometry import Polygon,box
from shapely.ops import triangulate
from shapely.strtree import STRtree

STATIC='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6'
MASS='48bd9431cfdf18efe221778e39fbba25d236fb58fdd96bd6813f3dec73483d67'
FAMILIES={'road-surface','sidewalk','curb','park-paving','park-lawn','urban-water','bulkhead','park-wall'}
def polygons(g):
    if g.is_empty:return []
    if g.geom_type=='Polygon':return [g]
    if hasattr(g,'geoms'):return [p for part in g.geoms for p in polygons(part)]
    return []
def audit(pads,world):
    index=json.loads((world/'world-static.index.json').read_text())
    raw=(world/'world-static.bin').read_bytes();mat=(world/'world-static.materials.bin').read_bytes()
    if index['schema']!='nyc-native-static.v1' or index['cellMeters']!=64 or index['recordBytes']!=48 or len(raw)!=index['bytes'] or sha(raw)!=STATIC or index['binarySHA256']!=STATIC or sha(mat)!=index['materialProtocol']['sha256'] or len(mat)!=index['fragments']*2:raise ValueError('source geometry identity')
    materials=index['materialProtocol']['materials']
    shapes=[Polygon([(v[0],v[2]) for v in p['vertices']]) for p in pads]
    if not all(g.is_valid and g.area>0 for g in shapes):raise ValueError('pad polygon')
    tree=STRtree(shapes);hits=[defaultdict(float) for _ in pads];touches=[0]*len(pads);tested=0
    for row in index['chunks']:
        if not -8<=row['x']<=7 or not -8<=row['z']<=7:continue
        o=row['offset'];n=row['count'];data=raw[o:o+row['bytes']]
        if o%48 or len(data)!=n*48 or sha(data)!=row['sha256']:raise ValueError('source cell')
        ox,oz=row['x']*64,row['z']*64
        # Query only cells touching at least one pad.
        if len(tree.query(box(ox,oz,ox+64,oz+64)))==0:continue
        for k in range(n):
            mid=struct.unpack_from('<H',mat,(o//48+k)*2)[0]
            if mid>=len(materials):raise ValueError('material id')
            family=materials[mid]['family']
            v=struct.unpack_from('<12f',data,k*48)
            if not all(math.isfinite(a) for a in v):raise ValueError('source vertex')
            # Protect known public surfaces regardless of height; also
            # preserve other near-ground source geometry conservatively.
            if family not in FAMILIES and not all(-.1<=v[j+1]<=.5 for j in (0,4,8)):continue
            tri=Polygon([(v[j]+ox,v[j+2]+oz) for j in (0,4,8)])
            if tri.area<=1e-10:continue
            tested+=1
            for idx in tree.query(tri):
                a=tri.intersection(shapes[idx]).area
                if a>1e-9:hits[idx][family]+=a;touches[idx]+=1
    return shapes,hits,touches,tested
def up(a,b,c):
    det=(b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0])
    if abs(det)<1e-9:return None
    return (a,c,b) if det>0 else (a,b,c)
def tess(g):
    # GEOS constrained triangulation covers polygon boundaries and holes.
    from shapely import constrained_delaunay_triangles
    for poly in polygons(g):
        for tri in constrained_delaunay_triangles(poly).geoms:
            if tri.area>1e-10:
                yield list(tri.exterior.coords)[:3]
def tile_mesh(nodes,cx,cz,entries):
    # Split each original 1m triangle by non-overlapping footprint polygons.
    # Outside fragments keep exactly the original affine survey surface.
    origin=(cx*64,cz*64)
    tree=STRtree([g for _,g in entries])
    out=[];orig_area=inside_area=outside_area=0;cut=0
    for z in range(origin[1],origin[1]+64):
        for x in range(origin[0],origin[0]+64):
            a,b,c,d=(nodes[(X,Z)]/100 for X,Z in ((x,z),(x+1,z),(x,z+1),(x+1,z+1)))
            for pts,heights in [([(x,z),(x+1,z+1),(x+1,z)],(a,d,b)), ([(x,z),(x,z+1),(x+1,z+1)],(a,c,d))]:
                tri=Polygon(pts);orig_area+=.5
                def height(X,Z):
                    u,v=X-x,Z-z
                    return a+(b-a)*u+(d-b)*v if pts[1]==(x+1,z+1) else a+(d-c)*u+(c-a)*v
                def add(coords,level=None):
                    q=[(f32(X),f32(height(X,Z) if level is None else level),f32(Z)) for X,Z in coords]
                    t=up(*q)
                    if t is not None:out.append(t)
                remain=tri
                for i in tree.query(tri):
                    p,g=entries[i];part=remain.intersection(g)
                    if part.area<=1e-10:continue
                    inside_area+=part.area;cut+=1
                    for coords in tess(part):add(coords,p['levelY'])
                    remain=remain.difference(g)
                outside_area+=remain.area
                if remain.equals(tri):add(pts)
                else:
                    for coords in tess(remain):add(coords)
    if abs(orig_area-inside_area-outside_area)>1e-5:raise ValueError('clipped area mismatch')
    quant_area=sum(abs((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0]))*.5 for a,b,c in out)
    if abs(quant_area-orig_area)>.01:raise ValueError('quantized area mismatch')
    return out,inside_area,cut
def run(padroot,world,dem,out):
    raw=(padroot/'level-pads.json').read_bytes();receipt=json.loads((padroot/'receipt.json').read_text());p=json.loads(raw)
    if receipt['bytes']!=len(raw) or sha(raw)!=receipt['sha256'] or p['sourceMassingSHA256']!=MASS or p['schema']!='nyc-v15-level-pad-candidate.v1':raise ValueError('pad identity')
    pads=[r for r in p['records'] if r['status']=='level-pad-candidate']
    if len(pads)!=71:raise ValueError('candidate count')
    shapes,hits,touches,tested=audit(pads,world)
    results=[];cells=defaultdict(list)
    for r,g,h,t in zip(pads,shapes,hits,touches):
        area=sum(h.values())
        # No positive-area overlaps above numeric epsilon. This sum is
        # conservative (source triangles can overlap). No road flattening.
        clear=area<=1e-6
        results.append(dict(id=r['id'],status='surface-screened-candidate' if clear else 'public-or-source-surface-conflict',projectedOverlapSum=area,overlapByFamily=dict(h),fragments=t,levelY=r['levelY']))
        if clear:
            a,b,c,d=g.bounds
            for z in range(math.floor(b/64),math.floor(d/64)+1):
                for x in range(math.floor(a/64),math.floor(c/64)+1):
                    if g.intersection(box(x*64,z*64,(x+1)*64,(z+1)*64)).area>1e-9:cells[(x,z)].append((r,g))
    nodes=load_pilot(dem) if cells else {}
    if out.exists():raise ValueError('output exists')
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/'Pads';stage.mkdir();rows=[]
        for (x,z),entries in sorted(cells.items()):
            mesh,area,split=tile_mesh(nodes,x,z,entries)
            data=b''.join(struct.pack('<9f',*(v for point in t for v in point)) for t in mesh)
            name=f'{x}_{z}.tri';(stage/name).write_bytes(data)
            rows.append(dict(x=x,z=z,file=name,triangles=len(mesh),sha256=sha(data),gradedArea=area,splitSourceTriangles=split,padIDs=[p['id'] for p,g in entries]))
        report=dict(schema='nyc-v15-screened-level-pads.v1',status='candidate-not-active',sourcePadSHA256=sha(raw),sourceStaticSHA256=STATIC,sourceElevationArtifact=16134910032,sourceFragmentsTested=tested,totalPads=len(pads),screenedPads=sum(r['status']=='surface-screened-candidate' for r in results),conflictingPads=sum(r['status']!='surface-screened-candidate' for r in results),gradedCells=len(rows),gradedArea=sum(r['gradedArea'] for r in rows),triangles=sum(r['triangles'] for r in rows),results=results,cells=rows,limitations=['original static surfaces only; other scene layers not checked','vertical pad edges, entrance, building transforms and runtime publication not integrated','survey previews not classified as driveable'])
        (stage/'audit-index.json').write_text(json.dumps(report,separators=(',',':')))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k not in ('results','cells')}))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('pads',type=Path);p.add_argument('world',type=Path);p.add_argument('dem',type=Path);p.add_argument('out',type=Path);a=p.parse_args();run(a.pads,a.world,a.dem,a.out)
