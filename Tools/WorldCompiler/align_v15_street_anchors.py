"""Candidate street anchor conversion, using verified original assets.
Survey height follows identical triangular lattice. Keep local offsets/IDs.
Unclassified lights and geometry are NOT approved for publication.
"""
import argparse,json,math,struct,os,tempfile
from collections import Counter,defaultdict
from pathlib import Path
from align_v15_massing import load_pilot,f32
from pack_v15_elevation import sha

def sample(nodes,x,z):
    if not all(math.isfinite(v) for v in (x,z)) or not(-512<=x<=512 and -512<=z<=512):return None
    X,Z=min(511,math.floor(x)),min(511,math.floor(z))
    a,b,c,d=(nodes.get((u,v)) for u,v in ((X,Z),(X+1,Z),(X,Z+1),(X+1,Z+1)))
    if any(v is None or v==-2147483648 for v in (a,b,c,d)):return None
    a,b,c,d=(v/100 for v in (a,b,c,d));u,v=x-X,z-Z
    return a+(b-a)*u+(d-b)*v if u>=v else a+(d-c)*u+(c-a)*v

def anchors(rows,nodes,kind):
    result=[];stats=Counter()
    for idx,r in enumerate(rows):
        x,z,y=(r.get('x'),r.get('z'),r.get('y',0))
        if not all(isinstance(v,(float,int)) and math.isfinite(v) for v in (x,z,y)):raise ValueError('anchor')
        h=sample(nodes,x,z)
        if h is None:stats['outside-or-missing']+=1;continue
        if kind=='lamp' and (r.get('store') or not r.get('spot') or y<=0):
            stats['attachment-review']+=1;continue
        if kind=='tree' and not(-.1<=y<=1.5):
            stats['elevated-site-review']+=1;continue
        result.append(dict(id=idx,x=x,z=z,originalY=y,offsetY=h,newY=f32(y+h),status='candidate-support-review' if kind=='tree' else 'candidate-pole-pair-review'))
        stats['candidate']+=1
    return result,dict(stats)

def run(world,dem,pads,out):
    nodes=load_pilot(dem)
    si=json.loads((world/'world-street.index.json').read_text())
    if si['schema']!='nyc-native-static.v1':raise ValueError('street schema')
    output={};sources={};counts={}
    for kind,name,countKey,hashKey in [('tree','world-tree-sites.json','treeSites','treeSitesSHA256'),('lamp','world-lamps.json','lampSites','lampSitesSHA256')]:
        raw=(world/name).read_bytes();rows=json.loads(raw)
        if sha(raw)!=si[hashKey] or len(rows)!=si[countKey]:raise ValueError('site identity')
        output[kind],counts[kind]=anchors(rows,nodes,kind);sources[kind]=sha(raw)
    # Real existing decorative pavement fixtures, not new placements.
    fi=json.loads((world/'furniture.index.json').read_text())
    poses=(world/'furniture-poses.bin').read_bytes()
    if fi['schema']!='nyc-native-furniture.v1' or len(poses)!=fi['poseBytes'] or sha(poses)!=fi['poseSHA256']:raise ValueError('furniture identity')
    sources['furniture']=sha(poses)
    fixtures=[];stats=Counter();offset=0
    for g in fi['groups']:
        if g['offset']!=offset or g['count']<=0:raise ValueError('pose group span')
        offset+=g['count']*80
        if offset>len(poses):raise ValueError('pose length')
        name=fi['types'][g['type']]['name']
        if name not in ('V14-Road-Manhole','V14-Road-Drain'):continue
        for k in range(g['count']):
            at=g['offset']+k*80
            p=struct.unpack_from('<20f',poses,at);x,y,z=p[12:15]
            if not all(math.isfinite(v) for v in p):raise ValueError('fixture pose')
            h=sample(nodes,x,z)
            if h is None:stats['outside-or-missing']+=1;continue
            radius=.4 if name.endswith('Manhole') else .25
            hs=[sample(nodes,x+u,z+v) for u,v in ((-radius,-radius),(-radius,radius),(radius,-radius),(radius,radius))]
            if None in hs:stats['missing-footprint']+=1;continue
            relief=max(hs+[h])-min(hs+[h])
            # A horizontal cover is only a candidate on very flat ground.
            # Sloped covers need an aligned road surface normal, not a DEM guess.
            if relief>.008:stats['slope-review']+=1;continue
            fixtures.append(dict(byteOffset=at,type=name,x=x,z=z,originalY=y,newY=f32(y+h),offsetY=h,reliefBound=relief,status='candidate-road-support-review'))
            stats['candidate']+=1
    if offset!=len(poses):raise ValueError('pose trailing bytes')
    output['surfaceFixtures']=fixtures;counts['surfaceFixtures']=dict(stats)
    audit=json.loads((pads/'audit-index.json').read_text())
    if audit['schema']!='nyc-v15-screened-level-pads.v1' or audit['totalPads']!=71 or audit['screenedPads']!=0:raise ValueError('pad audit identity')
    families=Counter();areas=defaultdict(float);combinations=Counter()
    for r in audit['results']:
        overlap=r['overlapByFamily']
        families.update(overlap.keys());combinations.update(['+'.join(sorted(overlap))])
        for k,v in overlap.items():areas[k]+=v
    summary=dict(conflictingPads=71,familyPadCounts=dict(families),summedProjectedOverlapByFamily=dict(areas),combinations=dict(combinations),note='Projected area may count overlapping triangles more than once; material does not establish ownership.')
    result=dict(schema='nyc-v15-street-anchor-candidate.v1',status='candidate-not-active',sourceElevationArtifact=16134910032,sourceWorldArtifact=16063494903,sourcePadAuditArtifact=16134882684,sourceSHA256=sources,counts=counts,padConflictBreakdown=summary,anchors=output)
    if out.exists():raise ValueError('output exists')
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/'StreetAnchors';stage.mkdir();raw=json.dumps(result,separators=(',',':')).encode()
        (stage/'street-anchors.json').write_bytes(raw)
        (stage/'receipt.json').write_text(json.dumps(dict(schema='nyc-v15-street-anchor-receipt.v1',bytes=len(raw),sha256=sha(raw))))
        os.rename(stage,out)
    print(json.dumps(dict(counts=counts,padConflictBreakdown=summary)))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('world',type=Path);p.add_argument('dem',type=Path);p.add_argument('pads',type=Path);p.add_argument('out',type=Path);a=p.parse_args();run(a.world,a.dem,a.pads,a.out)
