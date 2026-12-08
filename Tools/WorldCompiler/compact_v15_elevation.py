"""Lossless centimeter tile encoding for the runtime elevation atlas."""
import argparse,json,struct,tempfile,os
from pathlib import Path
from pack_v15_elevation import HEADER,MISSING,sha
def encode(raw):
    magic,x,z,s,n=HEADER.unpack_from(raw)
    if magic!=b'NYCELEV1' or s not in (1,2,4,8,16) or n!=64//s+1 or len(raw)!=24+n*n*4:raise ValueError('raw tile')
    h=struct.unpack_from('<'+'i'*(n*n),raw,24)
    v=[a for a in h if a!=MISSING]
    if not v or any(abs(a)>1000000 for a in v):raise ValueError('height')
    base=min(v)
    if max(v)-base>=65535:return raw,len(v)
    payload=HEADER.pack(b'NYCELEV2',x,z,s,n)+struct.pack('<i',base)+struct.pack('<'+'H'*len(h),*(65535 if a==MISSING else a-base for a in h))
    return (payload if len(payload)<len(raw) else raw),len(v)
def decode(data):
    magic,x,z,s,n=HEADER.unpack_from(data)
    if s not in (1,2,4,8,16) or n!=64//s+1:raise ValueError('header')
    if magic==b'NYCELEV1' and len(data)==24+n*n*4:return data
    if magic!=b'NYCELEV2' or len(data)!=28+n*n*2:raise ValueError('compact record')
    base=struct.unpack_from('<i',data,24)[0]
    h=struct.unpack_from('<'+'H'*(n*n),data,28)
    return HEADER.pack(b'NYCELEV1',x,z,s,n)+struct.pack('<'+'i'*len(h),*(MISSING if v==65535 else base+v for v in h))
def build(src,out):
    src,out=Path(src),Path(out)
    if out.exists():raise ValueError('output exists')
    i=json.loads((src/'index.json').read_text())
    if i['format']!='NYCELEV-PACK1' or i['verticalDatum']!='NAVD88' or i['spacing'] not in (1,2,4,8,16) or not 0<len(i['tiles'])<=250000:raise ValueError('index')
    n=64//i['spacing']+1;keys=set();rows=[];coverage=[];offset=0;count=0
    if (src/'height.bin').stat().st_size!=i['byteCount']:raise ValueError('file length')
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/'Elevation';stage.mkdir()
        with (src/'height.bin').open('rb') as f,(stage/'height.bin').open('wb') as g:
            for r in i['tiles']:
                key=(r['x'],r['z'])
                if key in keys or r['offset']!=offset or r['length']!=24+n*n*4:raise ValueError('index row')
                keys.add(key);raw=f.read(r['length']);offset+=len(raw)
                if len(raw)!=r['length'] or sha(raw)!=r['sha256'] or HEADER.unpack_from(raw)!=(b'NYCELEV1',*key,i['spacing'],n):raise ValueError('source tile')
                payload,valid=encode(raw)
                if decode(payload)!=raw:raise ValueError('round trip')
                count+=payload[:8]==b'NYCELEV2'
                rows.append(dict(r,offset=g.tell(),length=len(payload),sha256=sha(payload),decodedSHA256=r['sha256']))
                coverage.append(dict(x=key[0],z=key[1],valid=valid,total=n*n,coverage='complete' if valid==n*n else 'partial'))
                g.write(payload)
            if offset!=i['byteCount'] or f.read(1):raise ValueError('trailing bytes')
            size=g.tell()
        result=dict(format='NYCELEV-PACK2',verticalDatum='NAVD88',spacing=i['spacing'],byteCount=size,tiles=rows)
        (stage/'index.json').write_text(json.dumps(result,separators=(',',':'))+'\n')
        report=dict(schema='nyc-v15-compact-elevation.v1',sourceIndexSHA256=sha((src/'index.json').read_bytes()),sourceBytes=i['byteCount'],encodedBytes=size,tileCount=len(rows),compactTiles=count,rawTiles=len(rows)-count,exactRoundTrips=len(rows),completeTiles=sum(r['coverage']=='complete' for r in coverage),partialTiles=sum(r['coverage']=='partial' for r in coverage),coverage=coverage,status='survey-coverage-only-not-driveability')
        (stage/'coverage.json').write_text(json.dumps(report,separators=(',',':'))+'\n')
        for name in ('regional-receipt.json','seam-audit.json'):
            if (src/name).is_file():(stage/name).write_bytes((src/name).read_bytes())
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!='coverage'}))
def main():
    p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('output',type=Path);a=p.parse_args();build(a.source,a.output)
if __name__=='__main__':main()
