"""Build a paired candidate massing pack using real compact terrain.
Preserve every original ID, XZ footprint, material, height and facade field.
Only ordinary near-ground pilot-contained buildings are considered. No activation.
"""
import argparse,hashlib,json,math,struct,tempfile,os
from pathlib import Path
from compact_v15_elevation import decode
from pack_v15_elevation import HEADER,MISSING,sha

PILOT_MIN=-512
PILOT_MAX=512
SOURCE_HASH='bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65'
def f32(v):return struct.unpack('<f',struct.pack('<f',v))[0]

def load_pilot(root):
    i=json.loads((root/'index.json').read_text())
    if i['format']!='NYCELEV-PACK2' or i['verticalDatum']!='NAVD88' or i['spacing']!=1:raise ValueError('atlas format')
    nodes={};offset=0;keys=set()
    with (root/'height.bin').open('rb') as f:
        for r in i['tiles']:
            if r['offset']!=offset:raise ValueError('atlas offset')
            b=f.read(r['length']);offset+=len(b)
            if len(b)!=r['length'] or sha(b)!=r['sha256']:raise ValueError('stored hash')
            x,z=r['x'],r['z']
            if (x,z) in keys:raise ValueError('duplicate tile')
            keys.add((x,z))
            if not (-8<=x<=7 and -8<=z<=7):continue
            raw=decode(b)
            if sha(raw)!=r['decodedSHA256'] or HEADER.unpack_from(raw)!=(b'NYCELEV1',x,z,1,65):raise ValueError('decoded hash or cell')
            h=struct.unpack_from('<4225i',raw,24)
            for j in range(65):
                for k in range(65):
                    key=(x*64+k,z*64+j);v=h[j*65+k]
                    if key in nodes and nodes[key]!=v:raise ValueError('pilot seam')
                    nodes[key]=v
        if offset!=i['byteCount'] or f.read(1):raise ValueError('atlas span')
    if len(nodes)!=1025**2 or MISSING in nodes.values():raise ValueError('pilot coverage')
    return nodes

def envelope(nodes,x,z,w,d,ry):
    # A conservative enclosing integer rectangle includes every lattice node of
    # every triangle intersecting the rotated footprint. Extrema are bounds,
    # not an assertion about exact facade or entrance elevations.
    ex=(abs(math.cos(ry))*w+abs(math.sin(ry))*d)/2
    ez=(abs(math.sin(ry))*w+abs(math.cos(ry))*d)/2
    loX,hiX=math.floor(x-ex),math.ceil(x+ex)
    loZ,hiZ=math.floor(z-ez),math.ceil(z+ez)
    if min(loX,loZ)<PILOT_MIN or max(hiX,hiZ)>PILOT_MAX:return None
    values=[]
    for Z in range(loZ,hiZ+1):
        for X in range(loX,hiX+1):
            v=nodes.get((X,Z),MISSING)
            if v==MISSING:return None
            values.append(v)
    return min(values)/100,max(values)/100

def candidate(record,nodes):
    id,mat=struct.unpack_from('<II',record)
    x,y,z,w,h,d,ry,tone=struct.unpack_from('<8f',record,8)
    if mat>=6 or not(PILOT_MIN<=x<PILOT_MAX and PILOT_MIN<=z<PILOT_MAX):return None
    if not all(math.isfinite(v) for v in (x,y,z,w,h,d,ry,tone)) or min(w,h,d)<=0:raise ValueError('massing geometry')
    original=y-h/2
    if not -.1<=original<=.5:return dict(id=id,status='non-ground-base-review')
    limits=envelope(nodes,x,z,w,d,ry)
    if limits is None:return dict(id=id,status='boundary-or-coverage-review')
    low,high=limits
    # Preserve relative base and original above-ground height. Foundation
    # envelope is a separate candidate; no fake finished foundation mesh.
    newY=f32(y+high)
    newBase=newY-h/2
    if newBase<high-.101:raise ValueError('foundation upper bound')
    return dict(id=id,status='rigid-translation-candidate',originalSHA256=sha(record),originalY=y,newY=newY,originalBase=original,newBase=newBase,terrainLower=low,terrainUpper=high,foundationBottom=min(low,newBase),foundationTop=newBase,reliefBound=high-low,x=x,z=z,width=w,depth=d,height=h,yaw=ry)

def run(dem,world,out):
    nodes=load_pilot(dem)
    index=json.loads((world/'world-massing.index.json').read_text())
    original=(world/'world-massing.bin').read_bytes()
    if index['schema']!='nyc-native-massing.v2' or index['cellMeters']!=64 or index['recordBytes']!=48 or index['bytes']!=len(original) or sha(original)!=SOURCE_HASH or index['binarySHA256']!=SOURCE_HASH:raise ValueError('source massing identity')
    seen={};plans={};memberships={};rows=[];offset=0
    binary=bytearray(original)
    for row in index['chunks']:
        if row['offset']!=offset or row['bytes']!=row['count']*48:raise ValueError('cell span')
        raw=original[offset:offset+row['bytes']]
        if sha(raw)!=row['sha256']:raise ValueError('cell checksum')
        for p in range(offset,offset+row['bytes'],48):
            record=original[p:p+48]
            ident=struct.unpack_from('<I',record)[0]
            prior=seen.setdefault(ident,sha(record))
            if prior!=sha(record):raise ValueError('duplicate instance identity')
            if ident not in plans:plans[ident]=candidate(record,nodes)
            plan=plans[ident]
            if plan and plan['status']=='rigid-translation-candidate':
                struct.pack_into('<f',binary,p+12,plan['newY'])
                memberships[ident]=memberships.get(ident,0)+1
                if binary[p:p+12]!=record[:12] or binary[p+16:p+48]!=record[16:]:raise ValueError('nonvertical mutation')
        end=offset+row['bytes']
        rows.append(dict(row,sha256=sha(binary[offset:end])))
        offset=end
    if offset!=len(original):raise ValueError('trailing source')
    candidates=[v for v in plans.values() if v is not None]
    moved=[v for v in candidates if v['status']=='rigid-translation-candidate']
    if not moved:raise ValueError('empty candidate')
    for v in moved:v['memberships']=memberships[v['id']]
    out.parent.mkdir(parents=True,exist_ok=True)
    if out.exists():raise ValueError('output exists')
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/'MassingCandidate';stage.mkdir()
        # Same pack ABI, but stored outside NativeWorld; not a default replacement.
        next_index=dict(index,chunks=rows,binarySHA256=sha(binary))
        (stage/'world-massing.bin').write_bytes(binary)
        (stage/'world-massing.index.json').write_text(json.dumps(next_index,separators=(',',':')))
        report=dict(schema='nyc-v15-massing-foundation.v1',status='candidate-not-active',sourceWorldArtifact=16063494903,sourceElevationArtifact=16134910032,sourceMassingSHA256=SOURCE_HASH,candidateMassingSHA256=sha(binary),candidateBuildings=len(candidates),translatedBuildings=len(moved),unresolvedBuildings=len(candidates)-len(moved),translatedMemberships=sum(memberships.values()),maxReliefBoundMeters=max(v['reliefBound'] for v in moved),records=candidates)
        (stage/'foundation-plan.json').write_text(json.dumps(report,separators=(',',':')))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!='records'}))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('elevation',type=Path);p.add_argument('world',type=Path);p.add_argument('out',type=Path);a=p.parse_args();run(a.elevation,a.world,a.out)
