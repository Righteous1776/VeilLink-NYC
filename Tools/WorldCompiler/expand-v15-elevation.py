"""Expand the validated 1 m NYC pilot, retaining original source windows.

This is build-time only. Shards are reusable even if strict atlas stitching fails.
Survey coverage is not an assertion of land, drivable road or world activation.
"""
import argparse
import hashlib
import json
import shutil
import struct
import tempfile
import urllib.request
from pathlib import Path
from pack_v15_elevation import build, HEADER, MISSING, sha
from acquire_v15_noaa import CAT, build_region, canonical
from v15_regional_seams import reconcile

ORIGINS=[(x,z) for z in (-24,-8,8) for x in (-24,-8,8)]
CENTER=(-8,-8)
PILOT_LATTICE='ecab5f8625b793b8dbb7d695bd2d11b3d30ff03a49ee9d4704e6357f572a6386'

def acquire(root, pilot):
    root=Path(root);root.mkdir(parents=True,exist_ok=True)
    with urllib.request.urlopen(CAT,timeout=45) as f:
        catalog=f.read(8*1024*1024+1)
    if len(catalog)>8*1024*1024:raise ValueError('catalog size')
    for x,z in ORIGINS:
        target=root/f'{x}_{z}'
        if target.exists():raise ValueError('existing shard: validate/reuse explicitly')
        if (x,z)==CENTER:
            receipt=json.loads((Path(pilot)/'source-receipt.json').read_text())
            if receipt['mosaicSamplesSHA256']!=PILOT_LATTICE or receipt['worldCells']!=[-8,-8,16,16]:
                raise ValueError('wrong center pilot')
            shutil.copytree(pilot,target)
        else:
            build_region(catalog,target,x,z,16,16,1)
        print('V15 region acquired or reused',x,z,flush=True)

def merge(root,out,report=None):
    root=Path(root);out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
    receipts=[];rows=0;valid_samples=0;missing_samples=0
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        paths=[]
        for x,z in ORIGINS:
            region=root/f'{x}_{z}'
            receipt=json.loads((region/'source-receipt.json').read_text())
            index=json.loads((region/'index.json').read_text())
            rh=sha(canonical(receipt))
            if receipt['worldCells']!=[x,z,16,16] or receipt['spacing']!=1 or receipt['verticalDatum']!='NAVD88' or receipt['sourceUnits']!='us-ft':
                raise ValueError('wrong shard provenance')
            if (x,z)==CENTER and receipt['mosaicSamplesSHA256']!=PILOT_LATTICE:raise ValueError('center changed')
            if index['format']!='NYCELEV-PACK1' or index['spacing']!=1 or index['verticalDatum']!='NAVD88' or not 0<len(index['tiles'])<=256:
                raise ValueError('invalid shard index')
            receipts.append({'region':[x,z,16,16],'receiptSHA256':rh,'receipt':receipt,'tileCount':len(index['tiles'])})
            file=region/'height.bin'
            if file.stat().st_size!=index['byteCount']:raise ValueError('shard file size')
            offset=0;keys=set()
            with file.open('rb') as f:
                for r in index['tiles']:
                    X,Z=r['x'],r['z']
                    if not x<=X<x+16 or not z<=Z<z+16 or (X,Z) in keys or r['offset']!=offset or r['length']!=16924 or r['sourceSHA256']!=rh:
                        raise ValueError('shard row identity')
                    keys.add((X,Z));raw=f.read(r['length']);offset+=len(raw)
                    if len(raw)!=16924 or sha(raw)!=r['sha256'] or HEADER.unpack_from(raw)!=(b'NYCELEV1',X,Z,1,65):
                        raise ValueError('shard payload')
                    h=struct.unpack_from('<4225i',raw,24)
                    n=sum(v!=MISSING for v in h)
                    if not n or any(v!=MISSING and abs(v)>1000000 for v in h):raise ValueError('invalid height')
                    valid_samples+=n;missing_samples+=4225-n
                    p=Path(tmp)/f'{X}_{Z}.elev'
                    if p.exists():raise ValueError('duplicate global cell')
                    p.write_bytes(raw)
                    p.with_suffix('.elev.json').write_text(json.dumps(dict(format='NYCELEV1',verticalDatum='NAVD88',cell=[X,Z],spacingMeters=1,source=r['source'],sourceSHA256=rh,sourceUnits='us-ft',sha256=r['sha256'],validSamples=n,totalSamples=4225)))
                    paths.append(p);rows+=1
                if offset!=index['byteCount'] or f.read(1):raise ValueError('shard trailing data')
        # Only centimetre-scale representation differences may be reconciled.
        # Larger measured differences and missing-data disagreements block publication.
        seam_report=Path(report) if report else out.parent/'seam-audit.json'
        seam=reconcile(paths,seam_report)
        merged=build(paths,out)
        shutil.copyfile(seam_report,out/'seam-audit.json')
    result=dict(schema='nyc-v15-regional-atlas.v1',status='candidate-not-active',verticalDatum='NAVD88',spacing=1,requestedCells=[-24,-24,48,48],requestedAreaSquareMeters=3072**2,presentTiles=rows,missingTiles=48**2-rows,validTileSamples=valid_samples,missingTileSamples=missing_samples,byteCount=merged['byteCount'],centerReused=True,seamAudit=seam,regions=receipts)
    (out/'regional-receipt.json').write_bytes(canonical(result)+b'\n')
    print(json.dumps({k:v for k,v in result.items() if k!='regions'},indent=2))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest='command',required=True)
    a=sub.add_parser('acquire');a.add_argument('shards',type=Path);a.add_argument('pilot',type=Path)
    b=sub.add_parser('merge');b.add_argument('shards',type=Path);b.add_argument('output',type=Path);b.add_argument('--report',type=Path)
    args=p.parse_args()
    if args.command=='acquire':acquire(args.shards,args.pilot)
    else:merge(args.shards,args.output,args.report)
if __name__=='__main__':main()
