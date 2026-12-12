"""Stage a stand-alone NativeWorld for the first-person V15 terrain review.

Input is the original GitHub Actions ZIP archives, named <artifact ID>.zip.
Never mix this candidate with an existing build directory or a release.
"""
import argparse
import hashlib
from pathlib import Path
import tempfile
import shutil
import stat
import zipfile

# Producer run, artifact, digest, target directory, required ZIP prefix.
SOURCES = [
    (47828924921, 16063494903, "d1069743a5e08080c516a70c403af24df61316bb5ce2c5e81aca2173d733fa1e", "", ""),
    (47828924921, 16065880122, "de0efcb5e88e8bec59e56a879664a2c05422a3d77f0a5d3c553b9a2a76f633f9", "", "V14StreetAudio/"),
    (48207042966, 16238232419, "8c5572538b914b1d0af00c837c8d3dd01980b30dde1a220f8d4c1f6d1703ab88", "V15FrozenUrban", ""),
    (48207498049, 16238092939, "33c804b8ed17bfc67307df7c92fe944a31a7ae3373106f515d206a0f21d21502", "V15FrozenStaging", ""),
    (48569880328, 16417170825, "51c2c70fb53f1d2be8e22ab2fc97963a1c4d261327cd15303b644a3858c4ec71", "V15Ownership", ""),
]
STREET_SOURCES = [
    (48571542683, 16417388430, "53cee083d61ef569e52c3c74eedc9b0a779422c5cdce6a3ae30482308346d0fe", "V15PrimaryStreet", ""),
    (48967026594, 16613458411, "7faea77c6b8d60ff27c3f28090fc49fae41d49a928596d75498032448acffea1", "V15PrimaryStreetMesh", ""),
    (48967716333, 16613549091, "319c3f8644178bd98e0e62ed540c0380588c491c4be851a4fa6917d274c752f1", "V15PrimaryTrees", ""),
    (48980852489, 16619655511, "da0541c9f393152b69cd2850e81d6f09e4832b8fc954240285fab633e32a3f85", "V15PrimaryLamps", ""),
]


def extract_verified(z, world, target, prefix, occupied):
    """Reject ambiguous paths, links and overlapping output before extraction.

    All five archive digests are still checked independently. This additional
    inventory check prevents a valid archive from silently replacing an
    earlier producer's resource at the same bundle path.
    """
    selected = []
    seen = set()
    for info in z.infolist():
        name = info.filename
        if not name.startswith(prefix) or name.endswith("/"):
            continue
        parts = name.split("/")
        if (not name or name.startswith("/") or "\\" in name or
                any(p in ("", ".", "..") or ":" in p for p in parts)):
            raise ValueError(f"Unsafe archive path: {name!r}")
        mode = info.external_attr >> 16
        if stat.S_IFMT(mode) not in (0, stat.S_IFREG):
            raise ValueError(f"Nonregular archive resource: {name!r}")
        relative = Path(target, *parts)
        # iOS/macOS bundle paths may be case-insensitive. No alias is allowed.
        key = relative.as_posix().casefold()
        if key in seen or key in occupied:
            raise ValueError(f"Duplicate bundle resource: {relative}")
        if any(key.startswith(old + "/") or old.startswith(key + "/")
               for old in occupied | seen):
            raise ValueError(f"File/directory collision: {relative}")
        seen.add(key)
        selected.append((info, relative))
    if not selected:
        raise ValueError("Empty selected archive inventory")
    for info, relative in selected:
        path = world / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with z.open(info) as source, path.open("xb") as output:
            shutil.copyfileobj(source, output, 1024 * 1024)
        if path.stat().st_size != info.file_size:
            raise ValueError(f"Truncated resource: {relative}")
    occupied.update(seen)
    return len(selected)


def stage(archives, destination, street=False):
    if destination.exists():
        raise FileExistsError(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        world = Path(tmp) / "NativeWorld"
        occupied = set()
        for run, key, digest, target, prefix in SOURCES + (STREET_SOURCES if street else []):
            with (archives / f"{key}.zip").open("rb") as data:
                if hashlib.file_digest(data, "sha256").hexdigest() != digest:
                    raise ValueError(f"Incorrect archive for run {run}, artifact {key}")
                data.seek(0)
                with zipfile.ZipFile(data) as z:
                    count = extract_verified(z, world, target, prefix, occupied)
                    print(run, key, count, "files")
        for name in ["world-massing.bin", "V14StreetAudio/PROVENANCE.json",
                     "V15FrozenUrban/entropy-install.json", "V15FrozenStaging/receipt.json",
                     "V15Ownership/ownership.json"]:
            if not (world / name).is_file():
                raise ValueError(name)
        if street:
            for name in ("V15PrimaryStreet/alignment.json","V15PrimaryStreetMesh/street-mesh.json","V15PrimaryTrees/trees.json","V15PrimaryLamps/lamps.json"):
                if not (world/name).is_file():
                    raise ValueError(name)
        world.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--street",action="store_true")
    args = parser.parse_args()
    stage(args.archives, args.destination, args.street)
