#!/usr/bin/env python3
"""Build pinned LOD2 pilot packs independently of the world compiler."""
import argparse, hashlib, json, shutil
from pathlib import Path
lock=json.loads(Path(__file__).with_name('v14-vehicle-lod2-lock.json').read_text())
p=argparse.ArgumentParser();p.add_argument('staging',type=Path);p.add_argument('output',type=Path)
a=p.parse_args();src=a.staging.resolve();out=a.output.resolve()
def need(ok,msg):
    if not ok: raise ValueError(msg)
def checked(s,d,digest,size=None):
    b=s.read_bytes()
    need((size is None or len(b)==size) and hashlib.sha256(b).hexdigest()==digest,str(s))
    d.parent.mkdir(parents=True,exist_ok=True);d.write_bytes(b)
need(not out.exists(),'output must be new')
try:
    need({r['id'] for r in lock['records']}=={'family-sedan','city-bicycle','sport-motorcycle','light-helicopter'} and len(lock['records'])==4,'catalogue')
    for r in lock['records']:
        name=r['id'];need(r['lod']==2,'LOD')
        g=out/name/'geometry'/name
        checked(src/'converted-v14-vehicles'/r['index'],g/'lod2.json',r['indexSHA256'])
        checked(src/'converted-v14-vehicles'/r['geometry'],g/'lod2.meshbin',r['geometrySHA256'],r['geometryBytes'])
        troot=out/name/'textures'
        for t in r['textureManifest']['textures']:
            need(t['path']==t['sourceSHA256']+'.gpu','texture identity')
            checked(src/'converted-v14-textures'/t['path'],troot/t['path'],t['sha256'],t['bytes'])
        (troot/'GPU_TEXTURE_MANIFEST.json').write_text(json.dumps(r['textureManifest'],sort_keys=True,separators=(',',':'))+'\n')
        (out/name/'PROVENANCE.json').write_text(json.dumps({k:v for k,v in r.items() if k!='textureManifest'},indent=2)+'\n')
    print('V14_VEHICLE_LOD2_PACK',sum(f.stat().st_size for f in out.rglob('*') if f.is_file()),'bytes')
except BaseException:
    if out.exists():shutil.rmtree(out)
    raise
