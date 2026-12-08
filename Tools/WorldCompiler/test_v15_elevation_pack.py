import hashlib,json,struct,tempfile
from pathlib import Path
from pack_v15_elevation import build

with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    def tile(x,z,bad=False):
        n=5;s=16
        samples=[(x*4+i)*100+(z*4+j)*200+(1 if bad else 0) for j in range(n) for i in range(n)]
        raw=struct.pack('<8siiII25i',b'NYCELEV1',x,z,s,n,*samples)
        p=root/f'{x}_{z}.elev';p.write_bytes(raw)
        p.with_suffix('.elev.json').write_text(json.dumps(dict(format='NYCELEV1',verticalDatum='NAVD88',cell=[x,z],spacingMeters=s,sha256=hashlib.sha256(raw).hexdigest(),source='synthetic',sourceSHA256='a'*64,sourceUnits='m',validSamples=25,totalSamples=25)))
        return p
    a,b,c=tile(-1,0),tile(0,0),tile(0,1)
    result=build([a,b,c],root/'ok')
    assert result['byteCount']==3*124 and len(result['tiles'])==3
    for tiles in ([a,tile(0,0,True)],[a,a],[a,tile(0,1,True)]):
        try: build(tiles,root/'bad')
        except ValueError: assert not (root/'bad').exists()
        else: raise AssertionError('bad pack accepted')
    b=tile(0,0)
    b.write_bytes(b.read_bytes()[:-1]+b'x')
    try: build([b],root/'bad')
    except ValueError: pass
    else: raise AssertionError('modified tile accepted')
print('V15 pack indexing, shared edges/corners, duplicate and integrity rejection PASS')
