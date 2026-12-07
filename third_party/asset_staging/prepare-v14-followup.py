#!/usr/bin/env python3
"""Isolated follow-up intake: verify uploaded bytes, reuse pinned converter."""
import hashlib,json,struct,zipfile
from pathlib import Path
root=Path(__file__).resolve().parent
work=root/'v14-followup-work'
assert not work.exists(), 'fresh work directory required'
work.mkdir()
def sha(b):return hashlib.sha256(b).hexdigest()
def write_json(p,x):
    p.write_text(json.dumps(x,indent=2)+'\n')
def substitute(s,a,b):
    assert s.count(a)==1,a
    return s.replace(a,b)
sources=[];entries=[];required={}
for archive,manifest,reference in [
    ('V14_TEVY_SUV_V1.zip','V14_TEVY_SUV_V1_MANIFEST.json',False),
    ('V14_FRONT_LIGHT_SOURCE_REFERENCES.zip','V14_FRONT_LIGHT_SOURCE_REFERENCES.json',True),
]:
    m=json.loads((root/manifest).read_text())
    with zipfile.ZipFile(root/archive) as z:
        for f in m['files']:
            name=f['path'];vehicle=name.split('/')[0];lod=int(name[-5])
            matches=[i for i in z.infolist() if not i.is_dir() and (i.filename==name or i.filename.endswith('/'+name))]
            assert len(matches)==1 and matches[0].file_size==f['bytes'] and f['bytes']<4*1024*1024,name
            raw=z.read(matches[0]);assert sha(raw)==f['sha256'],name
            magic,version,length,jlen,jtype=struct.unpack_from('<5I',raw)
            assert magic==0x46546c67 and version==2 and length==len(raw) and jtype==0x4e4f534a and jlen<=len(raw)-20
            g=json.loads(raw[20:20+jlen])
            def triangles(n,ancestors):
                assert n not in ancestors
                node=g['nodes'][n]
                count=0
                if 'mesh' in node:
                    for p in g['meshes'][node['mesh']]['primitives']:
                        assert p.get('mode',4)==4
                        index=p.get('indices',p['attributes']['POSITION'])
                        k=g['accessors'][index]['count'];assert k%3==0
                        count+=k//3
                return count+sum(triangles(i,ancestors|{n}) for i in node.get('children',[]))
            count=sum(triangles(n,set()) for n in g['scenes'][g.get('scene',0)]['nodes'])
            assert count>0
            node_names={n.get('name') for n in g['nodes']}
            moving=f.get('moving_nodes',[])
            assert set(moving)<=node_names
            materials={x.get('name'):x for x in g['materials']}
            lamps=[f['material']] if reference else f['emissive_materials']
            for lamp in lamps:
                assert lamp in materials and any(v>0 for v in materials[lamp].get('emissiveFactor',[])),(name,lamp)
            if reference:
                for mesh,primitive in f['primitives']:
                    material=g['meshes'][mesh]['primitives'][primitive]['material']
                    assert g['materials'][material]['name']==f['material']
            req=['wheel_FL','wheel_FR','wheel_RL','wheel_RR'] if not reference else []
            assert set(req)<=node_names
            required[vehicle]=req
            dest=work/'tevy-v1'/name;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(raw)
            sources.append(dict(path=name,sha256=f['sha256'],lod=lod,sceneTriangles=count))
            entry=next((e for e in entries if e['id']==vehicle),None)
            if entry is None:
                entry=dict(id=vehicle,tier='A',category='vehicle',files=[]);entries.append(entry)
            entry['files'].append(dict(path=name,sha256=f['sha256'],bytes=f['bytes']))
assert len(sources)==5 and set(required)=={'suv','city-taxi','hatchback'}
write_json(work/'V14_RUNTIME_SELECTION.json',dict(entries=entries))
write_json(work/'tevy-v1'/'INTAKE_MANIFEST.json',dict(files=sources))
converter=(root/'convert-v14-vehicles.mjs').read_text()
line=next(l for l in converter.splitlines() if l.startswith('const requiredByMode='))
converter=substitute(converter,line,'const requiredByMode='+json.dumps(required)+';')
converter=substitute(converter,'records.length===16','records.length===5')
(work/'convert-v14-vehicles.mjs').write_text(converter)
verifier=(root/'verify-v14-conversion.py').read_text()
(work/'verify-v14-conversion.py').write_text(substitute(verifier,"len(m['records'])==16","len(m['records'])==5"))
transcode=(root/'transcode-v14-textures.mjs').read_text()
(work/'transcode-v14-textures.mjs').write_text(substitute(transcode,'results.length===37','results.length===manifest.textures.length'))
verify=(root/'verify-v14-textures.py').read_text()
verify=substitute(verify,"len(m['textures'])==37","len(m['textures'])>0")
verify+="\nsource=json.loads((root.parent/'converted-v14-vehicles'/'CONVERSION_MANIFEST.json').read_text())\nassert seen=={t['sha256'] for t in source['textures']}\n"
(work/'verify-v14-textures.py').write_text(verify)
print('V14_FOLLOWUP_SOURCE_VERIFIED',json.dumps(sources))
