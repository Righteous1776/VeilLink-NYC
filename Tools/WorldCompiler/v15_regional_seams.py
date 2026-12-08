"""Audit and conservatively reconcile regional shared boundary nodes.

Only equal-coverage differences <=2 cm are normalized to one existing measured
sample. Center region has precedence. Larger discrepancies are never averaged.
Original shards remain immutable; altered candidate tiles get derived provenance.
"""
import json
import struct
from collections import defaultdict
from pathlib import Path
from pack_v15_elevation import HEADER, MISSING, sha

LIMIT_CM=2
def region(x,z):return ((x+24)//16,(z+24)//16)
def canonical(o):return json.dumps(o,sort_keys=True,separators=(',',':')).encode()

def reconcile(paths,report):
    nodes=defaultdict(list)
    for path in paths:
        raw=path.read_bytes()
        magic,x,z,s,n=HEADER.unpack_from(raw)
        if (magic,s,n)!=(b'NYCELEV1',1,65) or len(raw)!=16924:raise ValueError('seam tile format')
        # Regional boundaries only; original shard edges already passed validation.
        for j in range(65):
            for i in (range(65) if z*64+j in (-512,512) else (0,64)):
                X,Z=x*64+i,z*64+j
                if X not in (-512,512) and Z not in (-512,512):continue
                k=j*65+i
                nodes[(X,Z)].append((path,x,z,k,struct.unpack_from('<i',raw,24+4*k)[0]))
    changes=defaultdict(list);conflicts=[];conflict_count=0;shared=0;different=0;max_cm=0;missing=0
    for key,refs in sorted(nodes.items()):
        if len({region(x,z) for _,x,z,_,_ in refs})<2:continue
        shared+=1
        vals={v for *_,v in refs}
        if len(vals)==1:continue
        different+=1
        if MISSING in vals:
            missing+=1;bad=True
        else:
            spread=max(vals)-min(vals);max_cm=max(max_cm,spread);bad=spread>LIMIT_CM
        if bad:
            conflict_count+=1
            if len(conflicts)<100:conflicts.append({'node':list(key),'valuesCm':sorted(vals)})
            continue
        # Retain exact measured value from the existing pilot when present.
        chosen=min(refs,key=lambda r:(region(r[1],r[2])!=(1,1),r[1],r[2]))[-1]
        for path,x,z,k,v in refs:
            if v!=chosen:changes[path].append([k,v,chosen])
    result=dict(schema='nyc-v15-seam-audit.v1',toleranceCm=LIMIT_CM,sharedNodes=shared,differentNodes=different,maxFiniteDifferenceCm=max_cm,missingDisagreements=missing,blockingNodes=conflict_count,firstConflicts=conflicts,changedTiles=0,changedSamples=0,changes=[])
    if not conflict_count:
        for path,edits in sorted(changes.items()):
            old=path.read_bytes();raw=bytearray(old)
            side=path.with_suffix(path.suffix+'.json');meta=json.loads(side.read_text())
            # Immutable center cannot be changed, including its corners.
            x,z=meta['cell']
            if region(x,z)==(1,1):raise ValueError('center seam inconsistency')
            for k,before,after in edits:
                if struct.unpack_from('<i',raw,24+4*k)[0]!=before:raise ValueError('changed source')
                struct.pack_into('<i',raw,24+4*k,after)
            derivation=dict(originalTileSHA256=sha(old),originalSourceSHA256=meta['sourceSHA256'],cell=[x,z],edits=edits,method='existing-measured-node-priority-v1')
            result['changes'].append(derivation)
            meta.update(sha256=sha(raw),source='NOAA-9307-derived-seam-v1',sourceSHA256=sha(canonical(derivation)))
            path.write_bytes(raw);side.write_text(json.dumps(meta))
        result['changedTiles']=len(changes);result['changedSamples']=sum(map(len,changes.values()))
    report=Path(report);report.parent.mkdir(parents=True,exist_ok=True)
    report.write_bytes(canonical(result)+b'\n')
    print(json.dumps({k:v for k,v in result.items() if k!='changes'},indent=2),flush=True)
    if conflict_count:raise ValueError('regional seam discrepancy exceeds candidate tolerance; inspect audit')
    return {k:v for k,v in result.items() if k not in ('changes','firstConflicts')}
