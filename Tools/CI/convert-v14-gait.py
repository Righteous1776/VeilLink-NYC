#!/usr/bin/env python3
"""Convert three straight CMU walk clips to bounded upper-body gait curves.
The existing game rig owns feet, pelvis, world root and collision. No full
skeleton or root-motion replacement. Keep native geometry and body proportions.
"""
import argparse,hashlib,importlib.util,json,math,re,shutil,zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("audit",HERE/"audit-v14-character-intake.py")
audit=importlib.util.module_from_spec(spec);spec.loader.exec_module(audit)
N=64
GAIT_SHA256="9d6d9f69c59f67233059d6c341b8b1e37fec0e709b354682424a08bd58471b57"
NAMES=["walk-slow-07_04.bvh","walk-normal-07_01.bvh","walk-brisk-07_12.bvh"]
def need(x,m):
    if not x:raise ValueError(m)
def add(a,b):return tuple(x+y for x,y in zip(a,b))
def sub(a,b):return tuple(x-y for x,y in zip(a,b))
def dot(a,b):return sum(x*y for x,y in zip(a,b))
def norm(a):return math.sqrt(dot(a,a))
def unit(a):
    n=norm(a);need(n>1e-8,"degenerate motion segment");return tuple(x/n for x in a)
def clamp(x,a,b):return max(a,min(b,x))
I=((1.,0.,0.),(0.,1.,0.),(0.,0.,1.))
def mul(a,b):return tuple(tuple(dot(row,col) for col in zip(*b)) for row in a)
def act(a,v):return tuple(dot(row,v) for row in a)
def rot(axis,deg):
    s,c=math.sin(math.radians(deg)),math.cos(math.radians(deg))
    return {"X":((1,0,0),(0,c,-s),(0,s,c)),"Y":((c,0,s),(0,1,0),(-s,0,c)),"Z":((c,-s,0),(s,c,0),(0,0,1))}[axis]
def fk(joints,row):
    cursor=0;points=[];orientations=[]
    for j in joints:
        t=list(j["offset"]);r=I
        for c in j["channels"]:
            v=row[cursor];cursor+=1
            if c.endswith("position"):t["XYZ".index(c[0])]+=v
            else:r=mul(r,rot(c[0],v))
        parent=j["parent"]
        if parent>=0:
            t=add(points[parent],act(orientations[parent],t));r=mul(orientations[parent],r)
        points.append(t);orientations.append(r)
    need(cursor==len(row),"FK channel coverage")
    return points
def curve(data,row):
    meta=audit.bvh(data,row);joints=meta["joints"];ids={j["name"]:i for i,j in enumerate(joints)}
    raw=data.decode("utf-8-sig").partition("MOTION")[2]
    header=re.match(r"\s*Frames\s*:\s*\d+\s*Frame\s+Time\s*:\s*[^\s]+\s*",raw)
    values=list(map(float,raw[header.end():].split()));cols=meta["channels"]
    frames=[fk(joints,values[i:i+cols]) for i in range(0,len(values),cols)]
    n=len(frames);dt=meta["frameTime"]
    delta=sub(frames[int(n*.9)][0],frames[int(n*.1)][0]);forward=unit((delta[0],0,delta[2]))
    # left-foot forward separation is a phase anchor; choose complete
    # consecutive peaks only, so noncyclic start/end frames are excluded.
    separation=[dot(sub(p[ids["LeftFoot"]],p[ids["RightFoot"]]),forward) for p in frames]
    smooth=[sum(separation[max(0,i-4):min(n,i+5)])/len(separation[max(0,i-4):min(n,i+5)]) for i in range(n)]
    threshold=min(smooth)+.67*(max(smooth)-min(smooth))
    peaks=[i for i in range(12,n-12) if smooth[i]>threshold and smooth[i]==max(smooth[i-12:i+13])]
    distinct=[]
    for i in peaks:
        if not distinct or (i-distinct[-1])*dt>=.45:distinct.append(i)
        elif smooth[i]>smooth[distinct[-1]]:distinct[-1]=i
    cycles=[(a,b) for a,b in zip(distinct,distinct[1:]) if .55<=(b-a)*dt<=1.9]
    need(cycles,"no complete gait cycle "+row["path"])
    def arm(p,side):
        u=unit(sub(p[ids[side+"ForeArm"]],p[ids[side+"Arm"]]))
        v=unit(sub(p[ids[side+"Hand"]],p[ids[side+"ForeArm"]]))
        flex=math.atan2(dot(u,forward),-u[1]);elbow=math.acos(clamp(dot(u,v),-1,1))
        return (clamp(flex,-.65,.65),clamp(elbow,0,.95))
    samples=[arm(p,"Left")+arm(p,"Right") for p in frames]
    out=[]
    for j in range(N):
        avg=[0.]*4
        for a,b in cycles:
            k=a+(b-a)*j/N;i=int(k);t=k-i
            for c in range(4):avg[c]+=(samples[i][c]*(1-t)+samples[i+1][c]*t)/len(cycles)
        out.append([round(x,6) for x in avg])
    need(max(x[0] for x in out)-min(x[0] for x in out)>.025,"nonmoving left arm")
    need(max(x[2] for x in out)-min(x[2] for x in out)>.025,"nonmoving right arm")
    return dict(source=row["path"],sourceSHA256=row["sha256"],cycles=len(cycles),cycleSeconds=round(sum((b-a)*dt for a,b in cycles)/len(cycles),6),samples=out)
def verify(root):
    lock=json.loads((HERE/"v14-character-intake-lock.json").read_text())
    pins={r["path"]:r for r in lock["files"]}
    data=(root/"GAIT.json").read_bytes();need(0<len(data)<=65536,"gait extent")
    need(hashlib.sha256(data).hexdigest()==GAIT_SHA256,"pinned derived motion digest")
    d=json.loads(data);need(d["schema"]==1 and d["samplesPerCycle"]==N and len(d["curves"])==3,"gait schema")
    for name,c in zip(NAMES,d["curves"]):
        need(c["source"]=="animation/"+name and c["sourceSHA256"]==pins[c["source"]]["sha256"] and c["cycles"]>=1 and .55<=c["cycleSeconds"]<=1.9 and len(c["samples"])==N,"gait provenance")
        for i,r in enumerate(c["samples"]):
            next_row=c["samples"][(i+1)%N]
            need(len(r)==len(next_row)==4 and max(abs(x-y) for x,y in zip(r,next_row))<=.15,"gait cyclic continuity")
            need(len(r)==4 and all(type(x) in (float,int) and math.isfinite(x) for x in r) and -.65<=r[0]<=.65 and 0<=r[1]<=.95 and -.65<=r[2]<=.65 and 0<=r[3]<=.95,"gait samples")
    need(hashlib.sha256((root/"SOURCE-TERMS.txt").read_bytes()).hexdigest()==pins["animation/SOURCE-TERMS.txt"]["sha256"],"motion terms")
    names={p.name for p in root.iterdir()};base={"GAIT.json","SOURCE-TERMS.txt","GAIT.sha256"}
    need(names==base or names==base|{"TURNS.json","TURNS.sha256"},"gait inventory")
    need((root/"GAIT.sha256").read_text().strip()==hashlib.sha256(data).hexdigest(),"gait digest")
    print("V14_GAIT_VERIFY PASS",sum(c["cycles"] for c in d["curves"]),N*3)
    return d
def build(staging,out):
    need(not out.exists(),"new output required")
    lock=json.loads((HERE/"v14-character-intake-lock.json").read_text());pins={r["path"]:r for r in lock["files"]}
    with zipfile.ZipFile(staging/"V14_BATCH09_AUDIO_ANIMATION.zip") as z:
        curves=[curve(audit.exact(z,pins["animation/"+n]),pins["animation/"+n]) for n in NAMES]
        terms=audit.exact(z,pins["animation/SOURCE-TERMS.txt"])
    out.mkdir(parents=True)
    d=dict(schema=1,samplesPerCycle=N,curves=curves)
    data=(json.dumps(d,separators=(",",":"))+"\n").encode()
    (out/"GAIT.json").write_bytes(data);(out/"GAIT.sha256").write_text(hashlib.sha256(data).hexdigest()+"\n");(out/"SOURCE-TERMS.txt").write_bytes(terms)
    verify(out)
    print("V14_GAIT_BUILD PASS",json.dumps([dict(source=c["source"],cycles=c["cycles"],seconds=c["cycleSeconds"]) for c in curves]))
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("path",type=Path);p.add_argument("output",type=Path,nargs="?");a=p.parse_args()
    verify(a.path) if a.output is None else build(a.path,a.output)
