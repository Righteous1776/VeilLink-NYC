#!/usr/bin/env python3
"""Convert the exact owner-supplied square source to the Xcode icon format.
No crop, artwork changes, generated graphics, alpha, or rounded corners."""
from pathlib import Path
import hashlib,subprocess,struct
root=Path(__file__).resolve().parents[2]
source=root/"Config/NYC-AppIcon-original.webp"
dest=root/"Apps/NYC-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
assert hashlib.sha256(source.read_bytes()).hexdigest()=="780cbb869d8d8da4346cd61cb1ed1233bdd3c864c6338f676de5ffddb8e53403", "owner icon source changed"
subprocess.run(["sips","-s","format","png","-z","1024","1024",str(source),"--out",str(dest)],check=True)
b=dest.read_bytes()
assert b[:8]==b"\x89PNG\r\n\x1a\n" and b[12:16]==b"IHDR"
width,height,depth,color=struct.unpack(">IIBB",b[16:26])
assert (width,height,depth,color)==(1024,1024,8,2), "AppIcon must be an opaque RGB square"
print("Owner AppIcon verified",hashlib.sha256(b).hexdigest())
