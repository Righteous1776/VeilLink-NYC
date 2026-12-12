"""Stage a stand-alone NativeWorld for the first-person V15 terrain review.

Input is the original GitHub Actions ZIP archives, named <artifact ID>.zip.
Never mix this candidate with an existing build directory or a release.
"""
import argparse
import hashlib
from pathlib import Path
import tempfile
import zipfile

# Producer run, artifact, digest, target directory, required ZIP prefix.
SOURCES = [
    (47828924921, 16063494903, "d1069743a5e08080c516a70c403af24df61316bb5ce2c5e81aca2173d733fa1e", "", ""),
    (47828924921, 16065880122, "de0efcb5e88e8bec59e56a879664a2c05422a3d77f0a5d3c553b9a2a76f633f9", "", "V14StreetAudio/"),
    (48207042966, 16238232419, "8c5572538b914b1d0af00c837c8d3dd01980b30dde1a220f8d4c1f6d1703ab88", "V15FrozenUrban", ""),
    (48207498049, 16238092939, "33c804b8ed17bfc67307df7c92fe944a31a7ae3373106f515d206a0f21d21502", "V15FrozenStaging", ""),
    (48569880328, 16417170825, "51c2c70fb53f1d2be8e22ab2fc97963a1c4d261327cd15303b644a3858c4ec71", "V15Ownership", ""),
]


def stage(archives, destination):
    if destination.exists():
        raise FileExistsError(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        world = Path(tmp) / "NativeWorld"
        for run, key, digest, target, prefix in SOURCES:
            with (archives / f"{key}.zip").open("rb") as data:
                if hashlib.file_digest(data, "sha256").hexdigest() != digest:
                    raise ValueError(f"Incorrect archive for run {run}, artifact {key}")
                data.seek(0)
                with zipfile.ZipFile(data) as z:
                    files = [n for n in z.namelist() if n.startswith(prefix) and not n.endswith("/")]
                    if not files or len(files) != len(set(files)):
                        raise ValueError(f"Invalid inventory {key}")
                    z.extractall(world / target, members=files)
                    print(run, key, len(files), "files")
        for name in ["world-massing.bin", "V14StreetAudio/PROVENANCE.json",
                     "V15FrozenUrban/entropy-install.json", "V15FrozenStaging/receipt.json",
                     "V15Ownership/ownership.json"]:
            if not (world / name).is_file():
                raise ValueError(name)
        world.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    stage(args.archives, args.destination)
