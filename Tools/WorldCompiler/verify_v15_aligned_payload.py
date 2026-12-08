"""Independent file hashes for the reused real aligned-ground artifact."""
import hashlib,json,sys
from pathlib import Path
root=Path(sys.argv[1]);idx=json.loads((root/'alignment-index.json').read_text())
assert idx['sourceStaticSHA256']=='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6'
def verify(name,size,digest):
    b=(root/name).read_bytes()
    assert len(b)==size and hashlib.sha256(b).hexdigest()==digest,name
for row in idx['tiles']:
    verify(f"{row['x']}_{row['z']}.tri",row['triangles']*36,row['geometrySHA256'])
    for p in row['pages']:
        for ext,record,key in [('metal',48,'geometrySHA256'),('mat',2,'materialSHA256'),('uvn',36,'attributeSHA256')]:
            verify(p['stem']+'.'+ext,p['triangles']*record,p[key])
print('V15 reused aligned payload checksums PASS')
