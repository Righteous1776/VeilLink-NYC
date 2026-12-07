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
STREET='V14StreetAudio'
INFRA='V14Infrastructure'
ENV='V14Environment'
MOTION='V14Motion'
ROOTS=tuple(x[0] for x in PACKS)+(STREET,INFRA,ENV,MOTION)
def require(ok,message):
    if not ok: raise ValueError(message)
def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
def expected(root):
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
    source=HERE/'v14-street-audio-lock.json'
    for row in json.loads(source.read_text())['files']:
        result[STREET+'/'+row['path']]=row['sha256']
    result[STREET+'/PROVENANCE.json']=digest(source)
    manifest=root/INFRA/'INFRASTRUCTURE.json'
    j=json.loads(manifest.read_text())
    limits={'fire-hydrant':(.52,.85,.52),'street_lamp_01':(.8,3.84,.8),'traffic-signal-lenses':(.29,1.01,.306),'modular_fire_escape':(6.67,9.77,1.43)}
    require(j['schema']==1 and len(j['rows'])==len(limits) and {r['id'] for r in j['rows']}==set(limits),'infrastructure manifest')
    pin=json.loads((HERE/'v14-infrastructure-lock.json').read_text())
    for row in j['rows']:
        id=row['id']
        source_id='traffic-signal-mast' if id=='traffic-signal-lenses' else id
        raw=next(f for g in pin['groups'] if g['id']==source_id for f in g['files'] if f['path'].endswith(('.gltf','.glb')))
        require(row['path']==id+'.meshbin' and row['sourceSHA256']==raw['sha256'],'infrastructure source')
        require(0<row['vertices']<=300000 and row['vertices']%3==0 and row['bytes']==row['vertices']*16 and row['triangles']==row['vertices']//3,'infrastructure extent')
        require(len(row['fitSize'])==3 and all(0<x<=y+1e-6 for x,y in zip(row['fitSize'],limits[id])),'infrastructure fit')
        require((root/INFRA/row['path']).stat().st_size==row['bytes'],'infrastructure length')
        require(0<=row['emissiveTriangles']<=row['triangles'],'emission coverage')
        require(row['uvEncoding']==('none' if id=='traffic-signal-lenses' else 'uv11x2-emission-bit22'),'street UV encoding')
        roles=['diff','nor_gl','arm']+(['aged_diff','aged_nor_gl','aged_arm'] if id=='fire-hydrant' else [])
        if id=='traffic-signal-lenses':
            require(row['vertices']==684 and row['emissiveTriangles']==0,'signal lens geometry');roles=[]
        if id=='modular_fire_escape':
            roles=[s+'_'+r for s in ('01','02') for r in ('diff','nor_gl','arm')]
            covered=0
            for part in row['parts']:
                require(part['firstVertex']==covered and part['vertexCount']>0 and part['vertexCount']%3==0 and part['hasUV'],'escape component span');covered+=part['vertexCount']
            require(len(row['parts'])==7 and covered==row['vertices'],'escape component coverage')
        require([x['role'] for x in row['textureFiles']]==roles,'street material roles')
        source_files=next(g['files'] for g in pin['groups'] if g['id']==source_id)
        for tex in row['textureFiles']:
            matches=[f for f in source_files if f['path'].endswith('/'+Path(tex['path']).name) and ('_aged_' in f['path'])==tex['role'].startswith('aged_')]
            require(len(matches)==1 and tex['path']==id+'/'+Path(matches[0]['path']).name and tex['sha256']==matches[0]['sha256'] and tex['bytes']==matches[0]['bytes'],'street source texture')
            result[INFRA+'/'+tex['path']]=tex['sha256']
        result[INFRA+'/'+row['path']]=row['sha256']
    result[INFRA+'/INFRASTRUCTURE.json']=digest(manifest)
    # The environment converter is source-pinned and verified independently.
    environment=root/ENV
    subprocess.run([sys.executable,str(HERE/'verify-v14-environment.py'),str(environment),'--require-gpu'],check=True,stdout=subprocess.DEVNULL)
    for f in sorted(environment.rglob('*')):
        require(not f.is_symlink(),'environment symlink')
        if f.is_file():result[ENV+'/'+f.relative_to(environment).as_posix()]=digest(f)
    motion=root/MOTION
    subprocess.run([sys.executable,str(HERE/'convert-v14-gait.py'),str(motion)],check=True,stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable,str(HERE/'convert-v14-turns.py'),str(motion)],check=True,stdout=subprocess.DEVNULL)
    for name in ('GAIT.json','GAIT.sha256','SOURCE-TERMS.txt','TURNS.json','TURNS.sha256'):
        result[MOTION+'/'+name]=digest(motion/name)
    return result
def verify(root):
    wanted=expected(root)
    actual={}
    for name in ROOTS:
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
def build(staging,followup,out,infra,environment):
    require(not out.exists(),'new output required')
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        target=Path(tmp)/'packs';target.mkdir()
        for name,stem,extra in PACKS:
            subprocess.run([sys.executable,str(HERE/('stage-v14-'+stem+'.py')),str(followup if extra else staging),str(target/name)],check=True)
        subprocess.run([sys.executable,str(HERE/'stage-v14-street-audio.py'),str(followup.parent),str(target/STREET)],check=True)
        (target/INFRA).mkdir()
        all_rows=json.loads((infra/'INFRASTRUCTURE.json').read_text())
        rows=[x for x in all_rows['rows'] if x['id'] in ('fire-hydrant','street_lamp_01','traffic-signal-lenses','modular_fire_escape')]
        for row in rows:
            shutil.copyfile(infra/row['path'],target/INFRA/row['path'])
            if row['textureFiles']:shutil.copytree(infra/row['id'],target/INFRA/row['id'])
        (target/INFRA/'INFRASTRUCTURE.json').write_text(json.dumps(dict(schema=1,rows=rows),indent=2)+'\n')
        shutil.copytree(environment,target/ENV)
        subprocess.run([sys.executable,str(HERE/'convert-v14-gait.py'),str(followup.parent),str(target/MOTION)],check=True)
        turns=Path(tmp)/'turns'
        subprocess.run([sys.executable,str(HERE/'convert-v14-turns.py'),str(followup.parent),str(turns)],check=True)
        for name in ('TURNS.json','TURNS.sha256'):shutil.copyfile(turns/name,target/MOTION/name)
        report=verify(target)
        (target/'V14VehiclePackReport.json').write_text(json.dumps(report,indent=2)+'\n')
        target.rename(out)
    return report
def install(src,dest):
    report=verify(src)
    require(report==json.loads((src/'V14VehiclePackReport.json').read_text()),'pack report mismatch')
    require(dest.is_dir() and not dest.is_symlink(),'invalid destination')
    for name in ROOTS:require(not (dest/name).exists(),'pack already present: '+name)
    # Stage all folders before installing, with cleanup on any failure.
    added=[]
    try:
        with tempfile.TemporaryDirectory(dir=dest) as tmp:
            temp=Path(tmp)
            for name in ROOTS:shutil.copytree(src/name,temp/name)
            require(verify(temp)==report,'copy mismatch')
            for name in ROOTS:
                (temp/name).rename(dest/name);added.append(dest/name)
        require(verify(dest)==report,'installed digest mismatch')
    except BaseException:
        for p in added:shutil.rmtree(p)
        raise
    return report
def main():
    parser=argparse.ArgumentParser()
    sub=parser.add_subparsers(dest='cmd',required=True)
    p=sub.add_parser('build');p.add_argument('staging',type=Path);p.add_argument('followup',type=Path);p.add_argument('out',type=Path);p.add_argument('infra',type=Path);p.add_argument('environment',type=Path)
    p=sub.add_parser('install');p.add_argument('src',type=Path);p.add_argument('dest',type=Path)
    p=sub.add_parser('verify');p.add_argument('root',type=Path)
    a=parser.parse_args()
    report=build(a.staging,a.followup,a.out,a.infra,a.environment) if a.cmd=='build' else install(a.src,a.dest) if a.cmd=='install' else verify(a.root)
    print('V14_RELEASE_VEHICLE_PACKS PASS',len(report['files']),'files',report['bytes'],'bytes')
if __name__=='__main__':main()
