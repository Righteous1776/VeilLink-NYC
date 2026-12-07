#!/usr/bin/env python3
"""Extract only hash-pinned model dependencies, never arbitrary archive paths."""
import hashlib,json,sys,zipfile
from pathlib import Path
src,out=map(Path,sys.argv[1:])
lock=json.loads(Path(__file__).with_name('v14-infrastructure-lock.json').read_text())
assert not out.exists();out.mkdir(parents=True)
for g in lock['groups']:
    folder=out/g['id'];folder.mkdir()
    for f in g['files']:
        name=f['path']
        if g['archive']:
            with zipfile.ZipFile(src/g['archive']) as z:
                matches=[i for i in z.infolist() if not i.is_dir() and (i.filename==name or i.filename.endswith('/'+name))]
                assert len(matches)==1 and matches[0].file_size==f['bytes'],name
                data=z.read(matches[0])
        else:data=(src/name).read_bytes()
        assert len(data)==f['bytes'] and hashlib.sha256(data).hexdigest()==f['sha256'],name
        rel=Path(name);assert not rel.is_absolute() and '..' not in rel.parts
        base=rel.name if rel.suffix in ('.gltf','.glb','.bin') else 'textures/'+rel.name
        dest=folder/base;dest.parent.mkdir(exist_ok=True);dest.write_bytes(data)
print('V14_INFRASTRUCTURE_SOURCE PASS')
