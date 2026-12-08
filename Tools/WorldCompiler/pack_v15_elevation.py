"""Build an indexed, offline terrain pack from validated NYCELEV1 tiles."""
import argparse
import hashlib
import json
import os
import struct
import tempfile
from pathlib import Path

HEADER=struct.Struct('<8siiII')
MISSING=-2147483648
MAX_TILES=250000

def sha(data): return hashlib.sha256(data).hexdigest()
def digest(s): return isinstance(s,str) and len(s)==64 and all(c in '0123456789abcdef' for c in s)

def build(paths, out):
    out=Path(out)
    if out.exists(): raise ValueError('output directory already exists')
    paths=list(paths)
    if not 0<len(paths)<=MAX_TILES: raise ValueError('tile count')
    rows=[]; edges={}; spacing=None
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/'Elevation';stage.mkdir()
        with (stage/'height.bin').open('wb') as dst:
            for p in sorted(map(Path,paths)):
                if not 24<p.stat().st_size<=24+65*65*4: raise ValueError('tile size')
                raw=p.read_bytes()
                side=p.with_suffix(p.suffix+'.json')
                if not 0<side.stat().st_size<=65536: raise ValueError('metadata size')
                m=json.loads(side.read_text())
                magic,x,z,s,n=HEADER.unpack_from(raw)
                if magic!=b'NYCELEV1' or s not in (1,2,4,8,16) or n!=64//s+1 or len(raw)!=24+4*n*n or not (-10000<=x<=10000 and -10000<=z<=10000): raise ValueError('tile header')
                if spacing is None: spacing=s
                if s!=spacing: raise ValueError('mixed spacing requires separate LOD packs')
                key=(x,z)
                if key in edges: raise ValueError('duplicate cell')
                if m.get('format')!='NYCELEV1' or m.get('verticalDatum')!='NAVD88' or m.get('cell')!=[x,z] or m.get('spacingMeters')!=s or m.get('sha256')!=sha(raw) or not digest(m.get('sourceSHA256')) or not isinstance(m.get('source'),str) or not 0<len(m['source'])<=512 or m.get('sourceUnits') not in ('m','us-ft'): raise ValueError('metadata mismatch')
                h=struct.unpack_from('<'+'i'*(n*n),raw,24)
                valid=sum(v!=MISSING for v in h)
                if not valid or any(v!=MISSING and abs(v)>1000000 for v in h) or m.get('validSamples')!=valid or m.get('totalSamples')!=n*n: raise ValueError('invalid samples')
                e=(h[:n],h[-n:],h[::n],h[n-1::n])
                for neighbor,our,their in [((x,z-1),0,1),((x,z+1),1,0),((x-1,z),2,3),((x+1,z),3,2)]:
                    if neighbor in edges and e[our]!=edges[neighbor][their]: raise ValueError('shared edge mismatch: '+str(key)+' / '+str(neighbor))
                for dx,dz,i,j in [(-1,-1,0,-1),(-1,1,-1,0),(1,-1,-1,0),(1,1,-1,0)]:
                    # Corner-only neighbors checked independently below.
                    q=edges.get((x+dx,z+dz))
                    if q is not None:
                        ours=e[0 if dz<0 else 1][0 if dx<0 else -1]
                        theirs=q[1 if dz<0 else 0][-1 if dx<0 else 0]
                        if ours!=theirs: raise ValueError('shared corner mismatch')
                edges[key]=e
                rows.append(dict(x=x,z=z,offset=dst.tell(),length=len(raw),sha256=sha(raw),source=m['source'],sourceSHA256=m['sourceSHA256']))
                dst.write(raw)
        size=(stage/'height.bin').stat().st_size
        index=dict(format='NYCELEV-PACK1',verticalDatum='NAVD88',spacing=spacing,byteCount=size,tiles=rows)
        (stage/'index.json').write_text(json.dumps(index,separators=(',',':'))+'\n')
        if (stage/'index.json').stat().st_size>64*1024*1024: raise ValueError('index size cap')
        os.rename(stage,out)
    return index

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('tiles',type=Path);p.add_argument('output',type=Path)
    a=p.parse_args();r=build(a.tiles.glob('*.elev'),a.output)
    print('tiles',len(r['tiles']),'bytes',r['byteCount'])
if __name__=='__main__':main()
