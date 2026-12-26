#!/usr/bin/env python3
"""Stage or verify immutable street surfaces and audio with exact provenance."""
import argparse
import hashlib
import json
from pathlib import Path
import zipfile

LOCK_PATH = Path(__file__).with_name("v14-street-audio-lock.json")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def file_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify(root, raw_lock, lock):
    """Verify the original source lock and every packaged file independently."""
    require(root.is_dir() and not root.is_symlink(), "street asset root must be a directory")
    expected = {entry["path"]: entry for entry in lock["files"]}
    require(len(expected) == len(lock["files"]) and "PROVENANCE.json" not in expected,
            "duplicate street asset lock path")
    actual = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), f"symlink in street bundle: {path}")
        if path.is_dir():
            continue
        require(path.is_file(), f"nonregular street bundle member: {path}")
        actual.add(path.relative_to(root).as_posix())
    require(actual == expected.keys() | {"PROVENANCE.json"}, "street asset membership mismatch")
    require((root / "PROVENANCE.json").read_bytes() == raw_lock, "street provenance lock drift")
    for name, entry in expected.items():
        path = root / name
        require(path.stat().st_size == entry["bytes"] and file_digest(path) == entry["sha256"],
                f"street asset size or digest mismatch: {name}")
        if entry.get("format") == "pcm_s16le":
            require(entry["frames"] * 2 == entry["bytes"] and entry["sampleRate"] == 24000
                    and entry["channels"] == 1, f"invalid PCM contract: {name}")
    return {
        "members": len(actual),
        "audioMembers": sum(name.startswith("audio/") for name in expected),
        "logicalBytes": len(raw_lock) + sum(entry["bytes"] for entry in expected.values()),
        "lockSHA256": hashlib.sha256(raw_lock).hexdigest(),
        "originalStagingCommit": lock["stagingCommit"],
    }


def stage(src, out, raw_lock, lock):
    out.mkdir(parents=True)
    for entry in lock["files"]:
        name = entry["sourcePath"]
        if entry["archive"]:
            with zipfile.ZipFile(src / entry["archive"]) as archive:
                matches = [info for info in archive.infolist()
                           if not info.is_dir() and
                           (info.filename == name or info.filename.endswith("/" + name))]
                require(len(matches) == 1 and matches[0].file_size == entry["bytes"],
                        f"missing or ambiguous street source: {name}")
                data = archive.read(matches[0])
        else:
            data = (src / name).read_bytes()
        require(len(data) == entry["bytes"] and hashlib.sha256(data).hexdigest() == entry["sha256"],
                f"street source size or digest mismatch: {name}")
        dest = out / entry["path"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    # Retain author, changes and share-alike terms alongside the original files.
    (out / "PROVENANCE.json").write_bytes(raw_lock)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    raw_lock = LOCK_PATH.read_bytes()
    lock = json.loads(raw_lock)
    if args.verify and len(args.paths) == 1:
        root, = args.paths
    elif not args.verify and len(args.paths) == 2:
        source, root = args.paths
        stage(source, root, raw_lock, lock)
    else:
        parser.error("supply SOURCE OUTPUT to stage or --verify BUNDLE to inspect")
    print(json.dumps(verify(root, raw_lock, lock), sort_keys=True))


if __name__ == "__main__":
    main()
