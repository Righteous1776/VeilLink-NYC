"""Independent stored/decoded hash check for the Linux real-data harness."""
import hashlib,json,sys
from pathlib import Path
from compact_v15_elevation import decode
root=Path(sys.argv[1]);i=json.loads((root/'index.json').read_text())
assert i['format']=='NYCELEV-PACK2'
offset=0
with (root/'height.bin').open('rb') as f:
    for r in i['tiles']:
        assert r['offset']==offset
        b=f.read(r['length']);assert len(b)==r['length']
        assert hashlib.sha256(b).hexdigest()==r['sha256']
        assert hashlib.sha256(decode(b)).hexdigest()==r['decodedSHA256']
        offset+=len(b)
    assert offset==i['byteCount'] and not f.read(1)
print('V15 compact stored and decoded hashes',len(i['tiles']),'PASS')
