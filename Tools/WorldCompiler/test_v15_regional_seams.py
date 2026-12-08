import tempfile,json,struct
from pathlib import Path
from pack_v15_elevation import HEADER,sha
from v15_regional_seams import reconcile
with tempfile.TemporaryDirectory() as d:
    root=Path(d)
    def fixture(x,y):
        p=root/f'{x}_0.elev'
        data=HEADER.pack(b'NYCELEV1',x,0,1,65)+struct.pack('<4225i',*([y]*4225))
        p.write_bytes(data);p.with_suffix('.elev.json').write_text(json.dumps(dict(cell=[x,0],sourceSHA256='a'*64,sha256=sha(data))))
        return p
    a,b=fixture(7,100),fixture(8,102);before=a.read_bytes()
    r=reconcile([a,b],root/'audit.json')
    assert r['changedSamples']==65 and r['maxFiniteDifferenceCm']==2 and a.read_bytes()==before
    assert struct.unpack_from('<i',b.read_bytes(),24)[0]==100
    assert struct.unpack_from('<i',b.read_bytes(),28)[0]==102
    b=fixture(8,103);beforeB=b.read_bytes()
    try:reconcile([a,b],root/'blocked.json')
    except ValueError:assert b.read_bytes()==beforeB and json.loads((root/'blocked.json').read_text())['blockingNodes']==65
    else:raise AssertionError('large discrepancy accepted')
print('V15 regional seam audit, immutable pilot, bounded normalization and refusal PASS')
