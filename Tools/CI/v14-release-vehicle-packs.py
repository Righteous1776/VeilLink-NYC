#!/usr/bin/env python3
"""Build and validate five pinned offline V14 packs, independent of the world."""
import argparse, hashlib, json, shutil, subprocess, sys, tempfile
from pathlib import Path

HERE=Path(__file__).resolve().parent
PACKS=(
    ('V14SedanPilot','sedan-pilot',False),
    ('V14MobilityPilot','mobility-pilot',False),
    ('V14VehicleLOD2','vehicle-lod2',False),
    ('V14TrafficLOD2','traffic-lod2',False),
    ('V14SUVLOD2','suv-lod2',True),
)
def require(ok,message):
    if not ok: raise ValueError(message)
def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
def expected():
    result={}
    for name,stem,followup in PACKS:
        lock=json.loads((HERE/('v14-'+stem+'-lock.json')).read_text())
        records=lock.get('records',[dict(lock,id='family-sedan',lod=1)])
        for r in records:
            sedan=stem=='sedan-pilot'
            prefix=Path(name) if sedan else Path(name)/r['id']
            g=prefix/'geometry'/r['id']/('lod'+str(r['lod']))
            result[g.with_suffix('.json').as_posix()]=r['indexSHA256']
            result[g.with_suffix('.meshbin').as_posix()]=r['geometrySHA256']
            for t in r['textureManifest']['textures']:
                require(t['path']==t['sourceSHA256']+'.gpu','texture path')
                result[(prefix/'textures'/t['path']).as_posix()]=t['sha256']
            if sedan:
                result[(prefix/'LICENSE.txt').as_posix()]=None
            else:
                result[(prefix/'textures'/'GPU_TEXTURE_MANIFEST.json').as_posix()]=hashlib.sha256((json.dumps(r['textureManifest'],sort_keys=True,separators=(',',':'))+'\n').encode()).hexdigest()
                result[(prefix/'PROVENANCE.json').as_posix()]=hashlib.sha256((json.dumps({k:v for k,v in r.items() if k!='textureManifest'},indent=2)+'\n').encode()).hexdigest()
    return result
def verify(root):
    wanted=expected()
    actual={}
    for name,_,_ in PACKS:
        folder=root/name
        require(folder.is_dir() and not folder.is_symlink(),str(folder))
        for p in sorted(folder.rglob('*')):
            require(not p.is_symlink(),str(p))
            if p.is_dir():continue
            require(p.is_file(),str(p))
            actual[p.relative_to(root).as_posix()]=p
    require(actual.keys()==wanted.keys(),'V14 pack inventory mismatch')
    rows=[]
    for rel,p in sorted(actual.items()):
        h=digest(p)
        require(wanted[rel] is None or wanted[rel]==h,'V14 pack digest mismatch: '+rel)
        rows.append(dict(name=rel,bytes=p.stat().st_size,sha256=h))
    return dict(schema=1,files=rows,bytes=sum(r['bytes'] for r in rows))
def build(staging,followup,out):
    require(not out.exists(),'new output required')
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        target=Path(tmp)/'packs';target.mkdir()
        for name,stem,extra in PACKS:
            subprocess.run([sys.executable,str(HERE/('stage-v14-'+stem+'.py')),str(followup if extra else staging),str(target/name)],check=True)
        report=verify(target)
        (target/'V14VehiclePackReport.json').write_text(json.dumps(report,indent=2)+'\n')
        target.rename(out)
    return report
def install(src,dest):
    report=verify(src)
    require(report==json.loads((src/'V14VehiclePackReport.json').read_text()),'pack report mismatch')
    require(dest.is_dir() and not dest.is_symlink(),'invalid destination')
    for name,_,_ in PACKS:require(not (dest/name).exists(),'pack already present: '+name)
    # Stage all folders before installing, with cleanup on any failure.
    added=[]
    try:
        with tempfile.TemporaryDirectory(dir=dest) as tmp:
            temp=Path(tmp)
            for name,_,_ in PACKS:shutil.copytree(src/name,temp/name)
            require(verify(temp)==report,'copy mismatch')
            for name,_,_ in PACKS:
                (temp/name).rename(dest/name);added.append(dest/name)
        require(verify(dest)==report,'installed digest mismatch')
    except BaseException:
        for p in added:shutil.rmtree(p)
        raise
    return report
def main():
    parser=argparse.ArgumentParser()
    sub=parser.add_subparsers(dest='cmd',required=True)
    p=sub.add_parser('build');p.add_argument('staging',type=Path);p.add_argument('followup',type=Path);p.add_argument('out',type=Path)
    p=sub.add_parser('install');p.add_argument('src',type=Path);p.add_argument('dest',type=Path)
    p=sub.add_parser('verify');p.add_argument('root',type=Path)
    a=parser.parse_args()
    report=build(a.staging,a.followup,a.out) if a.cmd=='build' else install(a.src,a.dest) if a.cmd=='install' else verify(a.root)
    print('V14_RELEASE_VEHICLE_PACKS PASS',len(report['files']),'files',report['bytes'],'bytes')
if __name__=='__main__':main()
