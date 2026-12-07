#!/usr/bin/env python3
"""Explicit offline pilot packaging. No world generation, Xcode or IPA."""
import argparse,hashlib,json,shutil
from pathlib import Path
HERE=Path(__file__).resolve().parent
lock=json.loads((HERE/'v14-sedan-pilot-lock.json').read_text())
p=argparse.ArgumentParser();p.add_argument('staging',type=Path);p.add_argument('output',type=Path)
a=p.parse_args();src=a.staging.resolve();out=a.output.resolve()
assert not out.exists(), 'output must be a new directory'
def checked(s,d,digest,size=None):
    b=s.read_bytes()
    assert size is None or len(b)==size,(s,'extent')
    assert hashlib.sha256(b).hexdigest()==digest,(s,'digest')
    d.parent.mkdir(parents=True,exist_ok=True);d.write_bytes(b)
try:
    g=src/'converted-v14-vehicles'/'family-sedan'
    target=out/'geometry'/'family-sedan'
    checked(g/'lod1.json',target/'lod1.json',lock['indexSHA256'])
    checked(g/'lod1.meshbin',target/'lod1.meshbin',lock['geometrySHA256'],lock['geometryBytes'])
    for t in lock['textureManifest']['textures']:
        assert t['path']==t['sourceSHA256']+'.gpu'
        checked(src/'converted-v14-textures'/t['path'],out/'textures'/t['path'],t['sha256'],t['bytes'])
    (out/'LICENSE.txt').write_text('Tevy Family Sedan; CC0 1.0. Original model https://tevy.dev/models/family-sedan . Geometry and texture format converted for NYC. No official affiliation.\n')
    print('V14_SEDAN_PILOT_PACK',sum(f.stat().st_size for f in out.rglob('*') if f.is_file()),'bytes')
except BaseException:
    if out.exists():shutil.rmtree(out)
    raise
