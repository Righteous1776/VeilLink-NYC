import struct
from pack_v15_elevation import HEADER,MISSING
from compact_v15_elevation import encode,decode
def fixture(h):return HEADER.pack(b'NYCELEV1',-1,2,16,5)+struct.pack('<25i',*h)
for h in ([MISSING]+list(range(-10,14)),[-1000000,1000000]+[0]*23,[500]*25):
    raw=fixture(h);p,v=encode(raw)
    assert decode(p)==raw and v==sum(x!=MISSING for x in h)
    if max(h[1:])-min(x for x in h if x!=MISSING)>=65535:assert p==raw
    else:assert len(p)<len(raw)
print('V15 compact tile exact round-trip and wide-range fallback PASS')
