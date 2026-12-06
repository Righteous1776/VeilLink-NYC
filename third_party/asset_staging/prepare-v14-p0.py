#!/usr/bin/env python3
"""Stage P0 non-vehicle assets from existing pinned archives only."""
import hashlib,json,struct,subprocess,zipfile,zlib,math,array,sys,shutil
from pathlib import Path,PurePosixPath
ROOT=Path(__file__).resolve().parent
OUT=ROOT/'converted-v14-p0'
PLAN=json.loads((ROOT/'V14_RUNTIME_SELECTION_V2.json').read_text())
ARCHIVES={
 'V14_BATCH08_NYC_MANIFEST.json':'V14_BATCH08_NYC_REALISTIC_ASSETS.zip',
 'V14_BATCH10_STREET_INFRASTRUCTURE_MANIFEST.json':'V14_BATCH10_STREET_INFRASTRUCTURE.zip',
 'V14_BATCH13_BGM_SFX_MANIFEST.json':'V14_BATCH13_BGM_SFX.zip'
}
def sha(b): return hashlib.sha256(b).hexdigest()
def read(entry,f):
    p=PurePosixPath(f['path'])
    assert not p.is_absolute() and '..' not in p.parts and f['license']=='CC0-1.0'
    if entry['manifest']=='ambientcg/PBR_1K_MANIFEST.json':
        b=(ROOT/'ambientcg'/str(p)).read_bytes()
    else:
        with zipfile.ZipFile(ROOT/ARCHIVES[entry['manifest']]) as z:
            # Support archives with one packaging directory; reject ambiguous matches.
            names=[n for n in z.namelist() if n==str(p) or n.endswith('/'+str(p))]
            assert len(names)==1,(entry['id'],p,names)
            info=z.getinfo(names[0]);assert info.file_size==f['bytes']<=16*1024*1024
            b=z.read(info)
    assert len(b)==f['bytes'] and sha(b)==f['sha256'],(entry['id'],p)
    return b
def ffmpeg(data,args):
    proc=subprocess.run(['ffmpeg','-v','error','-nostdin','-i','pipe:0',*args,'pipe:1'],input=data,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True)
    return proc.stdout
def png_rgb(w,h,b):
    assert len(b)==w*h*3
    def chunk(t,v):return struct.pack('>I',len(v))+t+v+struct.pack('>I',zlib.crc32(t+v)&0xffffffff)
    scan=b''.join(b'\0'+b[y*w*3:(y+1)*w*3] for y in range(h))
    return b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(scan,9))+chunk(b'IEND',b'')
def gray(b):
    x=ffmpeg(b,['-frames:v','1','-vf','format=gray','-f','rawvideo','-pix_fmt','gray'])
    assert len(x)==1024*1024
    return x
def role(p):
    p=p.lower()
    if 'ambientocclusion' in p:return 'ao'
    if 'roughness' in p or '_rough_' in p:return 'roughness'
    if 'normalgl' in p or '_nor_gl_' in p:return 'normal'
    if '_color' in p or '_diff_' in p:return 'color'
    raise ValueError(p)
def output(name,b,meta):
    p=OUT/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b)
    return {'path':name,'bytes':len(b),'sha256':sha(b),**meta}
def audio(data,loop):
    raw=ffmpeg(data,['-vn','-ac','1','-ar','24000','-f','s16le','-acodec','pcm_s16le'])
    assert len(raw)%2==0 and 2400<=len(raw)//2<=24000*100
    a=array.array('h');a.frombytes(raw)
    if sys.byteorder!='little':a.byteswap()
    # Prevent peak overload; do not amplify quiet material.
    peak=max(abs(x) for x in a)
    gain=min(1,28000/max(1,peak))
    a=array.array('h',(round(x*gain) for x in a))
    fade=0
    if loop:
        fade=12000 # 0.5s overlap; preserve most of the 88s recording
        assert len(a)>fade*3
        mix=array.array('h',(round(a[len(a)-fade+i]*(1-i/(fade-1))+a[i]*(i/(fade-1))) for i in range(fade)))
        a=mix+a[fade:len(a)-fade]
    else:
        edge=min(120,len(a)//4)
        for i in range(edge):
            a[i]=round(a[i]*i/max(1,edge-1));a[-1-i]=round(a[-1-i]*i/max(1,edge-1))
    samples=len(a)
    seam=abs(a[-1]-a[0])
    if sys.byteorder!='little':a.byteswap()
    payload=a.tobytes()
    # Native reader can use raw signed little-endian PCM; bounded 24k mono.
    return payload,{'format':'pcm_s16le','sampleRate':24000,'channels':1,'frames':samples,'loop':loop,'overlapFrames':fade,'seamDelta':seam}
def main():
    shutil.rmtree(OUT,ignore_errors=True);OUT.mkdir()
    entries=[x for x in PLAN['entries'] if x['id'] in PLAN['priority']['P0'] and x['category']!='vehicle']
    assert len(entries)==6
    results=[]
    for e in entries:
        blobs=[(f,read(e,f)) for f in e['files']]
        files=[]
        if e['category']=='material':
            maps={role(f['path']):(f,b) for f,b in blobs}
            assert set(maps)>={'color','normal','roughness'}
            for k in ('color','normal'):
                f,b=maps[k]
                # Validate the actual decoded image extent and keep authored JPEG.
                assert len(ffmpeg(b,['-frames:v','1','-f','rawvideo','-pix_fmt','rgb24']))==1024*1024*3
                files.append(output(f"materials/{e['id']}/{k}.jpg",b,{'role':k,'colorSpace':'sRGB' if k=='color' else 'linear','width':1024,'height':1024}))
            rough=gray(maps['roughness'][1]);ao=gray(maps['ao'][1]) if 'ao' in maps else bytes([255])*len(rough)
            packed=bytearray(len(rough)*3);packed[0::3]=ao;packed[1::3]=rough
            files.append(output(f"materials/{e['id']}/arm.png",png_rgb(1024,1024,packed),{'role':'ao-roughness-metalness','colorSpace':'linear','width':1024,'height':1024,'metalness':0,'aoDefault':255 if 'ao' not in maps else None}))
        elif e['category']=='audio':
            for f,b in blobs:
                pcm,meta=audio(b,e['id']=='rain-ambience')
                files.append(output('audio/'+PurePosixPath(f['path']).stem+'.pcm',pcm,meta))
        else:
            assert e['id']=='traffic-signal-mast'
            for f,b in blobs:
                assert struct.unpack_from('<4sII',b)==(b'glTF',2,len(b))
                n=struct.unpack_from('<I',b,12)[0];g=json.loads(b[20:20+n])
                assert all('uri' not in x for x in g.get('buffers',[])+g.get('images',[]))
                files.append(output('street/'+f['path'],b,{'format':'GLB','status':'verified_source_only','nodeNames':[x.get('name','') for x in g.get('nodes',[])],'requiredExtensions':g.get('extensionsRequired',[])}))
        results.append({'id':e['id'],'category':e['category'],'sourceManifest':e['manifest'],'sources':e['files'],'files':files})
    m={'schema':1,'status':'p0_nonvehicle_prepared_not_runtime_integrated','entries':results,'totalBytes':sum(f['bytes'] for e in results for f in e['files'])}
    (OUT/'P0_MANIFEST.json').write_text(json.dumps(m,indent=2)+'\n')
    for e in results:
        for f in e['files']:
            b=(OUT/f['path']).read_bytes();assert len(b)==f['bytes'] and sha(b)==f['sha256']
    print('V14_P0_NONVEHICLE',len(results),'groups',m['totalBytes'],'bytes')
if __name__=='__main__':main()
