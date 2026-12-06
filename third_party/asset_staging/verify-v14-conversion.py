#!/usr/bin/env python3
import hashlib,json,struct,math
from pathlib import Path
root=Path(__file__).resolve().parent/'converted-v14-vehicles'
m=json.loads((root/'CONVERSION_MANIFEST.json').read_text())
def sha(b):return hashlib.sha256(b).hexdigest()
assert len(m['records'])==16
for r in m['records']:
    b=(root/r['geometry']).read_bytes()
    jraw=(root/r['index']).read_bytes()
    assert len(b)==r['geometryBytes'] and sha(b)==r['geometrySHA256']
    assert sha(jraw)==r['indexSHA256']
    j=json.loads(jraw)
    assert j['schema']=='nyc-indexed-vehicle.v1' and j['triangles']==r['triangles']
    end=0
    for s in j['streams']:
        assert s['offset']%4==0 and s['offset']>=end and s['bytes']==4*s['count']*s['components']
        end=s['offset']+s['bytes']
        assert end<=len(b)
        if s['format']=='float32':
            assert all(math.isfinite(x[0]) for x in struct.iter_unpack('<f',b[s['offset']:end]))
        else:assert s['format']=='uint32'
    for mesh in j['meshes']:
        for p in mesh['primitives']:
            assert p['indexCount']%3==0
            if p['index'] is not None:
                s=j['streams'][p['index']]
                assert s['format']=='uint32' and max(x[0] for x in struct.iter_unpack('<I',b[s['offset']:s['offset']+s['bytes']]))<p['vertexCount']
    assert set(r['requiredNodes']) <= {n.get('name','') for n in j['nodes']}
for t in m['textures']:
    b=(root/t['path']).read_bytes()
    assert len(b)==t['bytes'] and sha(b)==t['sha256']
print('V14 indexed conversion independent verification PASS',len(m['records']), 'LODs',len(m['textures']),'unique textures')
