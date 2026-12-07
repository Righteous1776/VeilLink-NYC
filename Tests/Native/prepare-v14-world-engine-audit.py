#!/usr/bin/env python3
"""Read exact verified compiler artifact; export only native engine test inputs."""
import json,struct,sys
from pathlib import Path
root,out=map(Path,sys.argv[1:])
actors=json.loads((root/'actors.index.json').read_text())
f=json.loads((root/'furniture.index.json').read_text())
street=json.loads((root/'world-street.index.json').read_text())
poses=(root/'furniture-poses.bin').read_bytes()
sites={}
for g in f['groups']:
    name=f['types'][g['type']]['name']
    if name not in ('V14-Avenue-Signal-Lens','V14-Street-Signal-Lens'):continue
    axis=1 if name=='V14-Avenue-Signal-Lens' else 0
    for i in range(g['count']):
        x,z=struct.unpack_from('<2f',poses,g['offset']+i*80+72)
        key=(x,z)
        row=sites.setdefault(key,[0,0])
        row[axis]+=1
assert len(sites)==street['signalCoverage']['junctions']
assert sum(sum(v) for v in sites.values())==street['signalCoverage']['heads']
boxes=[]
for scope in ('manhattan','outer'):
    p=json.loads((root/f'landmark-collision-{scope}.json').read_text())
    assert p['schema']=='nyc-landmark-collision.v1'
    boxes.extend(p['rows'])
with out.open('w') as w:
    def emit(row):print(*row,file=w)
    emit([len(actors['lanes']),len(actors['curves']),len(sites),len(boxes)])
    for l in actors['lanes']:emit(l[k] for k in ('x','z','dx','dz','length'))
    for l in actors['curves']:emit(l[k] for k in ('from','to','x0','z0','x1','z1','x2','z2','x3','z3'))
    for (x,z),heads in sorted(sites.items()):emit([x,z,*heads])
    for b in boxes:emit(b[k] for k in ('minX','maxX','minY','maxY','minZ','maxZ'))
