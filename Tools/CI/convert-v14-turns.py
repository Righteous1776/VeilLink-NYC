#!/usr/bin/env python3
"""Convert all four pinned CMU turn sources into non-looping presentation curves.
Yaw and translation remain authoritative in the native simulation; only
body-local arm pitch/elbow flexion are consumed by the planted rig.
"""
import argparse, hashlib, importlib.util, json, math, re, zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("gait",HERE/"convert-v14-gait.py")
gait=importlib.util.module_from_spec(spec);spec.loader.exec_module(gait)
N=64
TURN_SHA256="48936e334355faf5e34f4ad78b5e40a25d33feae50fc9a3b07756541e0c2d27d"
NAMES=["turn-in-place-69_16.bvh","turn-in-place-opposite-69_18.bvh","walk-turn-right-90-69_20.bvh","walk-turn-left-90-69_24.bvh"]
def need(x,m):
    if not x:raise ValueError(m)
def wrap(x):return math.atan2(math.sin(x),math.cos(x))
def clamp(x,a,b):return max(a,min(b,x))
def convert(data,row,mode):
    meta=gait.audit.bvh(data,row);joints=meta["joints"];ids={j["name"]:i for i,j in enumerate(joints)}
    raw=data.decode("utf-8-sig").partition("MOTION")[2]
    h=re.match(r"\s*Frames\s*:\s*\d+\s*Frame\s+Time\s*:\s*[^\s]+\s*",raw)
    values=list(map(float,raw[h.end():].split()));cols=meta["channels"];dt=meta["frameTime"]
    frames=[gait.fk(joints,values[i:i+cols]) for i in range(0,len(values),cols)]
    def basis(p):
        lateral=gait.sub(p[ids["LeftUpLeg"]],p[ids["RightUpLeg"]])
        x,_,z=gait.unit((lateral[0],0,lateral[2]))
        # +X is anatomical left in native bind space. +Z is forward.
        return (-z,0,x)
    directions=[basis(p) for p in frames]
    heading=[math.atan2(d[0],d[2]) for d in directions]
    unwrapped=[heading[0]]
    for a,b in zip(heading,heading[1:]):unwrapped.append(unwrapped[-1]+wrap(b-a))
    radius=max(1,round(.1/dt))
    smooth=[sum(unwrapped[max(0,i-radius):min(len(frames),i+radius+1)])/len(unwrapped[max(0,i-radius):min(len(frames),i+radius+1)]) for i in range(len(frames))]
    # Find the largest sustained turn within a bounded 3.2-second window.
    # Penalize reversals, favor a compact primary turn over long idle tails.
    step=max(1,round(.04/dt));minlen=max(1,round(.45/dt));maxlen=round(3.2/dt)
    best=None
    for a in range(0,len(frames)-minlen,step):
        for b in range(a+minlen,min(len(frames),a+maxlen+1),step):
            angle=smooth[b]-smooth[a]
            if abs(angle)<math.radians(45):continue
            variation=sum(abs(smooth[k]-smooth[k-1]) for k in range(a+1,b+1))
            coherence=abs(angle)/max(variation,1e-9)
            if coherence<.68:continue
            # Prefer near-90-degree turns in walking clips; in-place may be larger.
            target=math.pi/2 if mode=="walk" else math.pi
            score=min(abs(angle),target)*coherence-.15*abs(abs(angle)-target)-.07*(b-a)*dt
            if best is None or score>best[0]:best=(score,a,b,angle,coherence)
    need(best is not None,"no sustained turn "+row["path"])
    _,a,b,angle,coherence=best
    # Resample in time, but store measured heading progress for diagnostics.
    # Native playback is bounded and never loops these transitions.
    def arm(p,d,side):
        u=gait.unit(gait.sub(p[ids[side+"ForeArm"]],p[ids[side+"Arm"]]))
        v=gait.unit(gait.sub(p[ids[side+"Hand"]],p[ids[side+"ForeArm"]]))
        return (clamp(math.atan2(gait.dot(u,d),-u[1]),-.65,.65),clamp(math.acos(clamp(gait.dot(u,v),-1,1)),0,.95))
    samples=[arm(p,d,"Left")+arm(p,d,"Right") for p,d in zip(frames,directions)]
    out=[];progress=[]
    for j in range(N):
        k=a+(b-a)*j/(N-1);i=min(b-1,int(k));t=k-i
        out.append([round(samples[i][c]*(1-t)+samples[i+1][c]*t,6) for c in range(4)])
        progress.append(round(clamp((smooth[i]*(1-t)+smooth[i+1]*t-smooth[a])/angle,0,1),6))
    progress[0]=0;progress[-1]=1
    # Monotone heading envelope used for angle-based interpolation.
    for i in range(1,N):progress[i]=max(progress[i],progress[i-1])
    need(max(max(abs(x-y) for x,y in zip(u,v)) for u,v in zip(out,out[1:]))<=.65,"turn interpolation discontinuity")
    need(max(max(s[c] for s in out)-min(s[c] for s in out) for c in range(4))>.025,"static arm turn")
    return dict(source=row["path"],sourceSHA256=row["sha256"],mode=mode,direction=1 if angle>0 else -1,
                durationSeconds=round((b-a)*dt,6),angleRadians=round(abs(angle),6),coherence=round(coherence,6),
                firstFrame=a,lastFrame=b,sourceFrames=len(frames),headingProgress=progress,samples=out)
def verify(root):
    pins={r["path"]:r for r in json.loads((HERE/"v14-character-intake-lock.json").read_text())["files"]}
    data=(root/"TURNS.json").read_bytes();need(0<len(data)<=65536,"turn data extent")
    d=json.loads(data);need(d["schema"]==1 and d["samplesPerTurn"]==N and len(d["turns"])==4,"turn schema")
    for i,(name,c) in enumerate(zip(NAMES,d["turns"])):
        need(c["source"]=="animation/"+name and c["sourceSHA256"]==pins[c["source"]]["sha256"],"turn provenance")
        need(c["mode"]==("stand" if i<2 else "walk") and c["direction"]==[1,-1,-1,1][i],"turn mode/direction")
        need(.4<=c["durationSeconds"]<=3.3 and .75<=c["angleRadians"]<=6.5 and .68<=c["coherence"]<=1.000001,"turn extent")
        need(0<=c["firstFrame"]<c["lastFrame"]<c["sourceFrames"] and len(c["samples"])==N,"turn frame extent")
        for s in c["samples"]:need(len(s)==4 and all(type(x) in (float,int) and math.isfinite(x) for x in s) and -.65<=s[0]<=.65 and 0<=s[1]<=.95 and -.65<=s[2]<=.65 and 0<=s[3]<=.95,"turn sample")
        p=c["headingProgress"];need(len(p)==N and p[0]==0 and p[-1]==1 and all(0<=a<=b<=1 for a,b in zip(p,p[1:])),"turn heading")
    for i in (0,2):need(d["turns"][i]["direction"]!=d["turns"][i+1]["direction"],"opposite turn pair")
    digest=hashlib.sha256(data).hexdigest()
    need(digest==TURN_SHA256 and (root/"TURNS.sha256").read_text().strip()==digest,"pinned turn digest")
    print("V14_TURNS_VERIFY PASS",digest,4*N)
    return d
def build(staging,out):
    pins={r["path"]:r for r in json.loads((HERE/"v14-character-intake-lock.json").read_text())["files"]}
    with zipfile.ZipFile(staging/"V14_BATCH09_AUDIO_ANIMATION.zip") as z:
        curves=[convert(gait.audit.exact(z,pins["animation/"+n]),pins["animation/"+n],"stand" if i<2 else "walk") for i,n in enumerate(NAMES)]
    out.mkdir(parents=True,exist_ok=False)
    data=(json.dumps(dict(schema=1,samplesPerTurn=N,turns=curves),separators=(",",":"))+"\n").encode()
    (out/"TURNS.json").write_bytes(data);(out/"TURNS.sha256").write_text(hashlib.sha256(data).hexdigest()+"\n")
    verify(out)
    print("V14_TURNS_BUILD PASS",json.dumps([{k:v for k,v in c.items() if k not in ("samples","headingProgress")} for c in curves]))
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("path",type=Path);p.add_argument("output",type=Path,nargs="?");a=p.parse_args()
    verify(a.path) if a.output is None else build(a.path,a.output)
