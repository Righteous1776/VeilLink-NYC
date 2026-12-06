import json,hashlib,math
from pathlib import Path
root=Path(__file__).resolve().parent/'converted-v14-textures'
m=json.loads((root/'GPU_TEXTURE_MANIFEST.json').read_text())
assert m['schema']=='nyc-gpu-textures.v1' and len(m['textures'])==37
seen=set();total=0
for t in m['textures']:
    assert t['sourceSHA256'] not in seen;seen.add(t['sourceSHA256'])
    assert t['path']==t['sourceSHA256']+'.gpu'
    b=(root/t['path']).read_bytes()
    assert len(b)==t['bytes'] and hashlib.sha256(b).hexdigest()==t['sha256']
    assert t['format'] in ('astc4x4','etc2rgba8') and t['transfer'] in ('sRGB','linear')
    end=0
    for i,l in enumerate(t['mips']):
        w=max(1,t['width']>>i);h=max(1,t['height']>>i);row=((w+3)//4)*16
        assert l=={'level':i,'width':w,'height':h,'offset':end,'bytes':row*((h+3)//4),'bytesPerRow':row}
        end+=l['bytes']
    assert end==len(b) and t['mips']
    total+=end
assert total==m['totals']['gpuBlockBytes']
print('V14_GPU_TEXTURE_BLOCK_VERIFICATION PASS',len(seen),total)
