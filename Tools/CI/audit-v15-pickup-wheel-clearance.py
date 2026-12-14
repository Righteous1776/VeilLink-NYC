#!/usr/bin/env python3
"""Measure body surface inside the conservative donor-wheel swept envelopes.

This is an art QA diagnostic, not exact mesh-mesh contact or runtime admission.
Wheel roll is enclosed by an axial slab and circumscribed radial polygon.
The source meshes and all original textures are unchanged.
"""
import importlib.util
import json
import math
import sys
from pathlib import Path

spec=importlib.util.spec_from_file_location("graft",Path(__file__).with_name("graft-v15-pickup-wheels.py"))
g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
SIDES=32
SAMPLES=(-.48,-.36,-.24,-.12,0.,.12,.24,.36,.48)
EPS=1e-9

def steering_angle(steering,base,lateral,front):
    if not front:return 0.
    a=-steering
    return math.atan2(base*math.sin(a),base*math.cos(a)-lateral*math.sin(a))

def local(point,hub,angle):
    x,y,z=(point[i]-hub[i] for i in range(3))
    c,s=math.cos(angle),math.sin(angle)
    return (c*x-s*z,y,s*x+c*z)

def envelope_planes(lo,hi,radius):
    g.check(math.isfinite(lo) and math.isfinite(hi) and lo<hi and radius>0,"envelope")
    p=[((1.,0.,0.),hi),((-1.,0.,0.),-lo)]
    for i in range(SIDES):
        angle=2*math.pi*i/SIDES
        p.append(((0.,math.cos(angle),math.sin(angle)),radius))
    return p

def clipped_area(face,planes):
    poly=[(p,tuple(float(i==j) for j in range(3))) for i,p in enumerate(face)]
    for plane in planes:
        poly,_=g.split_polygon(poly,plane)
        if len(poly)<3:return 0.
    return g.polygon_area(poly)

def bounds(face):
    return tuple(min(v[i] for v in face) for i in range(3)),tuple(max(v[i] for v in face) for i in range(3))

def box_near(hub,reach,box):
    return all(box[0][i]<=hub[i]+reach and box[1][i]>=hub[i]-reach for i in range(3))

def measure(body,points,hub,angle):
    relative=[local(p,hub,0.) for p in points]
    lo=min(p[0] for p in relative);hi=max(p[0] for p in relative)
    radius=max(math.hypot(p[1],p[2]) for p in relative)
    g.check(-1<lo<hi<1 and .05<radius<1,"donor envelope size")
    planes=envelope_planes(lo,hi,radius)
    # The circumscribed polygon is slightly larger than the radial circle.
    reach=math.hypot(max(abs(lo),abs(hi)),radius/math.cos(math.pi/SIDES))+EPS
    count=0;area=0.;hits=[]
    for ordinal,face,box in body:
        if not box_near(hub,reach,box):continue
        tri=tuple(local(v,hub,angle) for v in face)
        overlap=clipped_area(tri,planes)
        if overlap>1e-10:
            count+=1;area+=overlap
            hits.append((ordinal,overlap))
    hits.sort(key=lambda v:(-v[1],v[0]))
    return {"intersectingBodyFaces":count,"bodySurfaceInsideEnvelopeM2":area,
            "wheelRadiusM":radius,"axialMinM":lo,"axialMaxM":hi,
            "largestFaceOrdinals":[i for i,_ in hits[:12]]}

def audit(root,output):
    report=json.loads((root/"PICKUP_WHEEL_GRAFT.json").read_text())
    raw=(root/"lod0.json").read_bytes();geo=(root/"lod0.meshbin").read_bytes()
    g.check(report["recipe"]=="pickup-gt-wheel-graft-boundary-v2" and report["runtimeAdmitted"] is False
            and report["bodySourceSHA256"]==g.PINS[g.PICKUP] and report["donorSourceSHA256"]==g.PINS[g.DONOR]
            and g.sha(raw)==report["indexSHA256"] and g.sha(geo)==report["geometrySHA256"],"pinned candidate")
    index=json.loads(raw);worlds=g.scene_nodes(index)
    parent={c:i for i,n in enumerate(index["nodes"]) for c in n.get("children",[])}
    hubs={};wheel_points={n:[] for n in g.NAMES};body=[]
    wheel_faces={n:0 for n in g.NAMES}
    for i,m in worlds.items():
        name=index["nodes"][i].get("name")
        if name in g.NAMES:
            g.check(name not in hubs,"duplicate hub");hubs[name]=tuple(m[12:15])
        owner=None;node=i
        while node is not None:
            name=index["nodes"][node].get("name")
            if name in g.NAMES:
                g.check(owner is None,"nested wheels");owner=name
            node=parent.get(node)
        for p in g.primitives(index,i):
            vertices=[g.transform(m,v) for v in g.positions(index,geo,p)]
            faces=g.triangles(index,geo,p)
            if owner:
                wheel_points[owner].extend(vertices);wheel_faces[owner]+=len(faces)
            else:
                for f in faces:
                    tri=tuple(vertices[j] for j in f)
                    body.append((len(body),tri,bounds(tri)))
    g.check(set(hubs)==set(g.NAMES) and all(wheel_points.values()),"complete independent wheels")
    g.check(len(body)==16175 and sum(wheel_faces.values())==2000 and index["triangles"]==18175,"triangle census")
    base=(hubs["wheel_FL"][2]+hubs["wheel_FR"][2]-hubs["wheel_RL"][2]-hubs["wheel_RR"][2])/2
    center=(hubs["wheel_FL"][0]+hubs["wheel_FR"][0])/2
    g.check(abs(base-3.46)<1e-6,"wheelbase")
    rows=[]
    for name in g.NAMES:
        front=name in g.NAMES[:2]
        for steering in SAMPLES if front else (0.,):
            yaw=steering_angle(steering,base,hubs[name][0]-center,front)
            result=measure(body,wheel_points[name],hubs[name],yaw)
            rows.append(dict(wheel=name,steeringRadians=steering,wheelYawRadians=yaw,**result))
    g.check(len(rows)==20,"sample census")
    summary={"schema":1,"indexSHA256":g.sha(raw),"geometrySHA256":g.sha(geo),
             "candidateTriangles":18175,"bodyTriangles":len(body),"wheelTriangles":wheel_faces,
             "runtimeAdmitted":False,"method":"conservative roll cylinder / sampled Ackermann yaw / clipped surface area",
             "radialSides":SIDES,"wheelbaseM":base,"rows":rows,
             "limitations":["sampled steering, not continuous sweep","envelope may include empty wheel space",
                            "not exact mesh collision","manual visual review required"]}
    output.mkdir(parents=True,exist_ok=False)
    (output/"WHEEL_CLEARANCE_REVIEW.json").write_bytes(g.encoded(summary))
    lines=["wheel,steeringRadians,wheelYawRadians,intersectingBodyFaces,bodySurfaceInsideEnvelopeM2"]
    for r in rows:
        lines.append(",".join(str(r[k]) for k in ("wheel","steeringRadians","wheelYawRadians","intersectingBodyFaces","bodySurfaceInsideEnvelopeM2")))
    (output/"WHEEL_CLEARANCE_REVIEW.csv").write_text("\n".join(lines)+"\n")
    print("V15_PICKUP_WHEEL_ENVELOPE",json.dumps({"samples":len(rows),"maxBodyFaces":max(r["intersectingBodyFaces"] for r in rows),
          "maxBodyAreaM2":max(r["bodySurfaceInsideEnvelopeM2"] for r in rows),"runtimeAdmitted":False},sort_keys=True))
    return summary

if __name__=="__main__":
    g.check(len(sys.argv)==3,"usage: audit PACK OUTPUT")
    audit(Path(sys.argv[1]),Path(sys.argv[2]))
