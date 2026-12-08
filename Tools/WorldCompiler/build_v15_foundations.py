"""Generate solid foundation candidates and explicit collision membership.
No actual parcel or authored interior is reconstructed. The foundation box
is deliberately conservative; entries and high-relief cases need review.
"""
import argparse,json,math,struct,tempfile,os
from pathlib import Path
from pack_v15_elevation import sha
EXPECTED='48bd9431cfdf18efe221778e39fbba25d236fb58fdd96bd6813f3dec73483d67'
def f32(x):return struct.unpack('<f',struct.pack('<f',x))[0]
def foundation(plan,record):
    ident,mat=struct.unpack_from('<II',record)
    x,y,z,w,h,d,ry,tone=struct.unpack_from('<8f',record,8)
    if ident!=plan['id'] or mat>=6 or y!=plan['newY'] or [x,z,w,h,d,ry]!=[plan[k] for k in ('x','z','width','height','depth','yaw')]:raise ValueError('building identity')
    top=y-h/2
    bottom=plan['foundationBottom']
    if not math.isfinite(bottom) or bottom>top or abs(top-plan['foundationTop'])>1e-6:raise ValueError('foundation bound')
    # Below-ground margin is a game design choice, not surveyed foundation depth.
    lower=bottom-.05
    height=f32(top-lower)
    center=f32((lower+top)/2)
    if height<=0 or center-height/2>bottom+1e-5 or center+height/2<top-1e-5:raise ValueError('foundation precision')
    return dict(id=ident,x=x,z=z,halfX=w/2,halfZ=d/2,yaw=ry,foundationY=center,foundationHeight=height,minimumY=center-height/2,maximumY=y+h/2,buildingBase=top,buildingTop=y+h/2,reliefBound=plan['reliefBound'],status='solid-envelope-candidate')

def run(root,out):
    report=json.loads((root/'foundation-plan.json').read_text())
    index=json.loads((root/'world-massing.index.json').read_text())
    binary=(root/'world-massing.bin').read_bytes()
    if report['schema']!='nyc-v15-massing-foundation.v1' or report['candidateMassingSHA256']!=EXPECTED or index['binarySHA256']!=EXPECTED or sha(binary)!=EXPECTED:raise ValueError('source candidate identity')
    plans={r['id']:r for r in report['records'] if r['status']=='rigid-translation-candidate'}
    if len(plans)!=944:raise ValueError('translated count')
    seen={};members={};offset=0;cells=[]
    for r in index['chunks']:
        if r['offset']!=offset or r['bytes']!=r['count']*48:raise ValueError('source span')
        raw=binary[offset:offset+r['bytes']]
        if len(raw)!=r['bytes'] or sha(raw)!=r['sha256']:raise ValueError('source hash')
        offset+=len(raw);ids=[]
        for p in range(0,len(raw),48):
            record=raw[p:p+48];id=struct.unpack_from('<I',record)[0]
            if id not in plans:continue
            row=foundation(plans[id],record)
            if id in seen and seen[id]!=row:raise ValueError('duplicate inconsistency')
            seen[id]=row;members[id]=members.get(id,0)+1;ids.append(id)
        if ids:
            if len(ids)!=len(set(ids)):raise ValueError('duplicate cell id')
            cells.append(dict(x=r['x'],z=r['z'],ids=sorted(ids)))
    if offset!=len(binary) or set(seen)!=set(plans) or any(members[k]!=plans[k]['memberships'] for k in plans):raise ValueError('membership coverage')
    result=dict(schema='nyc-v15-solid-foundations.v1',status='candidate-not-active',sourceMassingSHA256=EXPECTED,buildings=len(seen),memberships=sum(members.values()),cells=cells,rows=[seen[k] for k in sorted(seen)])
    out.parent.mkdir(parents=True,exist_ok=True)
    if out.exists():raise ValueError('output exists')
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/'FoundationCandidate';stage.mkdir()
        raw=json.dumps(result,separators=(',',':')).encode()
        (stage/'foundations.json').write_bytes(raw)
        (stage/'receipt.json').write_text(json.dumps(dict(schema='nyc-v15-foundation-receipt.v1',sha256=sha(raw),bytes=len(raw),sourceMassingSHA256=EXPECTED,status='candidate-not-active')))
        os.rename(stage,out)
    print(json.dumps(dict(buildings=len(seen),memberships=sum(members.values()),cells=len(cells),maxFoundationHeight=max(r['foundationHeight'] for r in seen.values()),bytes=len(raw))))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('output',type=Path);a=p.parse_args();run(a.source,a.output)
