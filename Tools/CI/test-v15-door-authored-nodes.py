#!/usr/bin/env python3
import importlib.util
import json
import math
import pathlib
import struct

HERE=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("nodes",HERE/"audit-v15-door-authored-nodes.py")
nodes=importlib.util.module_from_spec(spec)
spec.loader.exec_module(nodes)

def check(ok,message):
    if not ok:raise AssertionError(message)

def reject(call):
    try:call()
    except ValueError:return
    raise AssertionError("bad source accepted")

def near(a,b):
    return all(abs(x-y)<1e-8 for x,y in zip(a,b))

def glb(doc):
    data=json.dumps(doc).encode()
    data+=b" "*((-len(data))%4)
    return struct.pack("<4sIIII",b"glTF",2,20+len(data),len(data),0x4e4f534a)+data

doc={"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],
     "nodes":[{"name":"root","translation":[10,0,0],"rotation":[0,math.sqrt(.5),0,math.sqrt(.5)],"children":[1]},
              {"name":"leaf","translation":[1,2,3],"mesh":0}],
     "meshes":[{"primitives":[{}]}],
     "animations":[{"name":"open","channels":[{"target":{"node":1,"path":"rotation"}}]}]}
raw=glb(doc)
check(nodes.glb_json(raw)==doc,"exact GLB JSON")
reject(lambda:nodes.glb_json(raw[:-1]))
reject(lambda:nodes.glb_json(b"bad"+raw[3:]))
world,chain=nodes.tree(doc)[1]
check(chain==[0,1],"parent chain")
check(near(nodes.point(world,[0,0,0]),[13,2,-1]),"column-major parent transform")
check(near(nodes.point(world,[1,0,0]),[13,2,-2]),"rotated local axis")
metadata={"parts":[{"node":1,"name":"leaf","bounds":[[13,2,-2],[13.2,4,-1]],"vertexCount":6}]}
r=nodes.source_record(doc,"leaf",metadata)
check(r["sourceTriangles"]==2,"primitive count")
check(near(r["authoredNodeOrigin"],[13,2,-1]),"authored origin retained")
check(len(r["sourceAnimationChannelsOnAncestry"])==1,"source animation channel")
check(not r["authoredHingeCertified"] and not r["productionAdmitted"],"metadata not mechanism approval")
reject(lambda:nodes.source_record(doc,"absent",metadata))
reject(lambda:nodes.source_record(doc,"leaf",{"parts":[]}))
reject(lambda:nodes.local({"matrix":nodes.identity(),"translation":[0,0,0]}))
reject(lambda:nodes.local({"rotation":[0,0,0,0]}))
cycle={"nodes":[{"children":[0]}],"scenes":[{"nodes":[0]}]}
reject(lambda:nodes.tree(cycle))
ambiguous={"nodes":[{"children":[1]},{"children":[]}],"scenes":[{"nodes":[0,1]}]}
reject(lambda:nodes.tree(ambiguous))
print("V15_DOOR_AUTHORED_NODE_ANALYTIC PASS")
