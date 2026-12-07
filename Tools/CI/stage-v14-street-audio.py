#!/usr/bin/env python3
"""Stage immutable street surface and audio assets with exact provenance."""
import hashlib,json,zipfile,sys
from pathlib import Path
src,out=map(Path,sys.argv[1:])
lock=json.loads(Path(__file__).with_name('v14-street-audio-lock.json').read_text())
assert not out.exists()
out.mkdir(parents=True)
for f in lock['files']:
    name=f['sourcePath']
    if f['archive']:
        with zipfile.ZipFile(src/f['archive']) as z:
            matches=[i for i in z.infolist() if not i.is_dir() and (i.filename==name or i.filename.endswith('/'+name))]
            assert len(matches)==1 and matches[0].file_size==f['bytes'],name
            data=z.read(matches[0])
    else:
        data=(src/name).read_bytes()
    assert len(data)==f['bytes'] and hashlib.sha256(data).hexdigest()==f['sha256'],name
    dest=out/f['path'];dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(data)
    if f.get('format')=='pcm_s16le':
        assert f['frames']*2==len(data) and f['sampleRate']==24000 and f['channels']==1
# Full source, author, changes and share-alike terms accompany the files.
# See https://creativecommons.org/licenses/by-sa/4.0/ for field audio terms.
(out/'PROVENANCE.json').write_bytes(Path(__file__).with_name('v14-street-audio-lock.json').read_bytes())
