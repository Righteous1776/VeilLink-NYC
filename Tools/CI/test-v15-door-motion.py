#!/usr/bin/env python3
"""Independent analytic fixtures for rigid candidate evidence."""
import importlib.util
import math
import pathlib

HERE=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("motion",HERE/"audit-v15-door-motion.py")
motion=importlib.util.module_from_spec(spec)
spec.loader.exec_module(motion)

def check(ok,message):
    if not ok:
        raise AssertionError(message)

def panel(lo,hi,y0,y1,z):
    a,b,c,d=(lo,y0,z),(hi,y0,z),(hi,y1,z),(lo,y1,z)
    return [(a,b,c),(a,c,d)]

def reject(f):
    try:
        f()
    except ValueError:
        return
    raise AssertionError("invalid source accepted")

wall=panel(-1.2,-.5,0,2.5,0)+panel(.5,1.2,0,2.5,0)+panel(-.5,.5,2.1,2.5,0)
leaf=panel(-.5,.5,0,2.1,0)
floor=[((-1.2,0,-1.2),(1.2,0,-1.2),(1.2,0,1.2)),
       ((-1.2,0,-1.2),(1.2,0,1.2),(-1.2,0,1.2))]
parts=[{"name":"fixed","firstTriangle":0,"triangles":len(wall)},
       {"name":"leaf","firstTriangle":len(wall),"triangles":len(leaf)}]
fixed,moving,first=motion.split(wall+leaf,parts,"leaf",2)
check(fixed==wall and moving==leaf and first==len(wall),"exact separate source object")
reject(lambda:motion.split(wall+leaf,parts,"leaf",3))
reject(lambda:motion.split(wall+leaf,parts+parts,"leaf",2))
reject(lambda:motion.split(wall+leaf,parts,"absent",2))
bounds=motion.extent(wall+leaf)
closed={"kind":"hinge","pivotXZ":[-.5,0],"degrees":0}
opened={"kind":"hinge","pivotXZ":[-.5,0],"degrees":90}
check(motion.evaluate(wall,leaf,floor,1.2,closed,bounds)["supportedCenters"]==0,
      "closed source blocks")
row=motion.evaluate(wall,leaf,floor,1.2,opened,bounds)
check(row["supportedCenters"]==1,"open rotated source permits clearance")
check(row["totalTriangles"]==len(wall)+len(leaf),"no original triangle removed")
check(row["fixedGeometryPreserved"] and not row["productionAdmitted"],"diagnostic only")
check(row["maximumEdgeError"]<1e-9,"rigid exact edge lengths")
point=motion.apply_point((.5,1,0),opened)
check(abs(point[0]+.5)<1e-8 and abs(point[2]+1)<1e-8,"known rigid transform")
report=motion.sweep(wall,leaf,floor,1.2,opened,bounds)
check(report["frames"]==19 and report["openFrames"]>0,"sample whole motion")
check(report["maximumTriangleCount"]==len(wall)+len(leaf),"every frame retains geometry")
check(not report["physicalSweepCertified"],"door-world sweep not implied")
raised={"kind":"vertical","metres":2.2}
row=motion.evaluate(wall,leaf,floor,1.2,raised,bounds)
check(row["supportedCenters"]==1 and row["outsideOriginalVerticalEnvelope"],
      "raised rigid leaf requires separate overhead mechanism")
check(row["totalTriangles"]==len(wall)+len(leaf),"raised leaf retained")
for angle in range(-110,111,5):
    transform={"kind":"hinge","pivotXZ":[-.5,0],"degrees":angle}
    transformed,error=motion.transform_mesh(leaf,transform)
    check(len(transformed)==len(leaf) and error<1e-9,"signed rigid sweep")
    check(motion.extent(transformed)[0][1]==0,"hinge preserves elevation")
print("V15_DOOR_MOTION_ANALYTIC PASS")
