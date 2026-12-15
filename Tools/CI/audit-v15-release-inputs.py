#!/usr/bin/env python3
"""V15 release-input census; read-only, no IPA, no asset mutation.

Measure actual staged .app bytes and independently stream each regular
file through raw DEFLATE. This models a file-only ZIP, not Apple's signed
distribution or an installed footprint. Duplicates are evidence only:
paths, permissions, licenses and runtime identity may require every copy.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
import os
from pathlib import Path
import stat
import tempfile
import unittest
import zlib

TARGET = 500_000_000
CHUNK = 1024 * 1024
ZIP32_LIMIT = 0xFFFFFFFF
SCHEMA = "nyc-v15-release-input-census.v1"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def fingerprint(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_size,
            info.st_mtime_ns, info.st_ctime_ns)


def checked_root(root):
    root = Path(root).absolute()
    info = root.lstat()
    require(stat.S_ISDIR(info.st_mode) and not root.is_symlink(),
            "input root must be a real directory")
    return root


def discover(root):
    """Fail on links/special objects instead of silently dropping payload."""
    def on_error(error):
        raise error
    found = []
    for directory, dirs, files in os.walk(root, topdown=True,
                                          onerror=on_error, followlinks=False):
        dirs.sort()
        files.sort()
        for name in dirs:
            path = Path(directory) / name
            require(stat.S_ISDIR(path.lstat().st_mode),
                    f"unsupported directory entry: {path.relative_to(root)}")
        for name in files:
            path = Path(directory) / name
            info = path.lstat()
            relative = path.relative_to(root).as_posix()
            require(stat.S_ISREG(info.st_mode), f"unsupported member: {relative}")
            require("\\" not in relative and all(ord(c) >= 32 for c in relative),
                    f"ambiguous member name: {relative!r}")
            found.append((relative, fingerprint(info)))
    return sorted(found)


def classify(relative):
    parts = relative.split("/")
    lower = relative.lower()
    # Classification describes bytes, not authorization to exclude them.
    if lower.endswith((".wav", ".flac", ".m4a", ".aac", ".ogg", ".mp3",
                       ".aiff", ".caf", ".aif")) or any(
                       p.lower() in ("audio", "sounds", "music") for p in parts):
        return "audio"
    if parts[0] in ("City", "Boroughs"):
        return "legacy-runtime"
    if parts[0] == "NativeWorld":
        if len(parts) > 1 and (parts[1].startswith("world-") or
                any(word in parts[1].lower() for word in
                    ("terrain", "regional", "foundation", "road", "massing", "ground"))):
            return "world-and-contact"
        return "native-models-and-other-world"
    if parts[0] in ("Frameworks", "PlugIns") or lower.endswith(
            (".metallib", ".dylib", ".a")) or (
            len(parts) == 1 and "." not in parts[0]):
        return "executable-and-shaders"
    return "other-required-review"


def review_flags(relative):
    parts = relative.lower().split("/")
    flags = []
    if any(p.endswith((".dsym", ".swift", ".cpp", ".h", ".mm", ".map",
                       ".pdb", ".xcresult")) for p in parts):
        flags.append("source-or-debug-review")
    if any(p in ("tests", "fixtures", "diagnostics", "__pycache__", ".git")
           for p in parts):
        flags.append("diagnostic-or-archive-review")
    if any(p.endswith((".p12", ".pem", ".key", ".mobileprovision"))
           for p in parts):
        flags.append("signing-material-review")
    return flags


def measure(root, relative, expected, level):
    path = root / relative
    # Do not follow a leaf symlink swapped in after discovery. Compare
    # inode, size and timestamps before and after the entire read.
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    digest = hashlib.sha256()
    compressor = zlib.compressobj(level, zlib.DEFLATED, -15)
    logical = compressed = 0
    fd = os.open(path, flags)
    with os.fdopen(fd, "rb") as stream:
        require(fingerprint(os.fstat(stream.fileno())) == expected,
                f"changed before read: {relative}")
        while True:
            data = stream.read(CHUNK)
            if not data:
                break
            logical += len(data)
            digest.update(data)
            compressed += len(compressor.compress(data))
        compressed += len(compressor.flush())
        require(fingerprint(os.fstat(stream.fileno())) == expected,
                f"changed during read: {relative}")
    require(logical == expected[3] and fingerprint(path.lstat()) == expected,
            f"changed after read: {relative}")
    return dict(path=relative, logicalBytes=logical,
                sha256=digest.hexdigest(), deflateBytes=compressed,
                modeledPayloadBytes=min(logical, compressed),
                modeledMethod="deflate" if compressed < logical else "store",
                category=classify(relative), reviewFlags=review_flags(relative))


def zip_model(rows, prefix):
    """Explicit file-only ZIP model, with ZIP64 allowances when needed.

    No encryption, data descriptors, directory records, alignment, extended
    timestamps, archive comment or final signing changes. Name overhead is
    counted twice; sizes/offsets use conservative ZIP64 extras. This is a
    reproducible estimate, not an upper bound on arbitrary ZIP producers.
    """
    local = central = payload = 0
    for row in rows:
        name_bytes = len((prefix + row["path"]).encode("utf-8"))
        require(0 < name_bytes <= 65535, "ZIP member name extent")
        size = row["modeledPayloadBytes"]
        large = max(size, row["logicalBytes"]) >= ZIP32_LIMIT
        offset_large = local >= ZIP32_LIMIT
        local_extra = 20 if large else 0
        central_extra = (4 + (16 if large else 0) + (8 if offset_large else 0)
                         if large or offset_large else 0)
        row["modeledMemberBytes"] = size + 76 + 2 * name_bytes + local_extra + central_extra
        local += size + 30 + name_bytes + local_extra
        central += 46 + name_bytes + central_extra
        payload += size
    zip64 = len(rows) >= 65535 or max(local, central, local + central) >= ZIP32_LIMIT
    end = 98 if zip64 else 22
    return dict(payloadBytes=payload, localBytes=local, centralBytes=central,
                endBytes=end, archiveBytes=local + central + end,
                zip64=zip64)


def census(root, level=6, prefix="Payload/NYC.app/"):
    require(type(level) is int and 0 <= level <= 9, "compression level")
    require(isinstance(prefix, str) and prefix.endswith("/") and
            not prefix.startswith("/") and "\\" not in prefix and
            all(p not in ("", ".", "..") for p in prefix[:-1].split("/")),
            "invalid archive prefix")
    root = checked_root(root)
    before = discover(root)
    require(before, "empty staged input")
    rows = [measure(root, relative, stamp, level) for relative, stamp in before]
    require(discover(root) == before, "input inventory changed during census")
    model = zip_model(rows, prefix)
    by_category = defaultdict(lambda: dict(files=0, logicalBytes=0,
                                          modeledMemberBytes=0))
    groups = defaultdict(list)
    for row in rows:
        bucket = by_category[row["category"]]
        bucket["files"] += 1
        bucket["logicalBytes"] += row["logicalBytes"]
        bucket["modeledMemberBytes"] += row["modeledMemberBytes"]
        groups[(row["sha256"], row["logicalBytes"])].append(row)
    duplicates = []
    for (digest, logical), members in sorted(groups.items()):
        if len(members) < 2:
            continue
        duplicates.append(dict(sha256=digest, logicalBytes=logical,
            paths=[r["path"] for r in members],
            repeatedLogicalBytes=logical * (len(members) - 1),
            repeatedModeledPayloadBytes=sum(r["modeledPayloadBytes"]
                                           for r in members[1:])))
    identity = hashlib.sha256(json.dumps(
        [[r["path"], r["logicalBytes"], r["sha256"]] for r in rows],
        ensure_ascii=False, separators=(",", ":")).encode("utf-8")).hexdigest()
    logical = sum(r["logicalBytes"] for r in rows)
    require(sum(v["modeledMemberBytes"] for v in by_category.values()) +
            model["endBytes"] == model["archiveBytes"], "ZIP accounting")
    return dict(schema=SCHEMA, inputIdentitySHA256=identity, prefix=prefix,
                compressionLevel=level, zlibVersion=zlib.ZLIB_RUNTIME_VERSION,
                inputFiles=len(rows), logicalBytes=logical, targetBytes=TARGET,
                modeledZIP=model, modeledBelowTarget=model["archiveBytes"] < TARGET,
                modeledMarginBytes=TARGET-model["archiveBytes"],
                categoryTotals=dict(sorted(by_category.items())),
                duplicateGroups=duplicates,
                duplicateLogicalBytes=sum(r["repeatedLogicalBytes"] for r in duplicates),
                duplicateModeledPayloadBytes=sum(r["repeatedModeledPayloadBytes"] for r in duplicates),
                reviewFlaggedFiles=sum(bool(r["reviewFlags"]) for r in rows),
                files=rows, actualIPA=False, releaseAccepted=False,
                scope="staged regular files only; no signing, packaging, or device validation")


class Fixtures(unittest.TestCase):
    def test_exact_zip32_model_and_duplicates(self):
        import zipfile
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "stage"
            root.mkdir()
            (root / "NativeWorld").mkdir()
            (root / "NativeWorld" / "world-roads.bin").write_bytes(b"ROAD" * 700000)
            (root / "copy.bin").write_bytes(b"ROAD" * 700000)
            (root / "zero").write_bytes(b"")
            (root / "shader.metallib").write_bytes(bytes(range(256)) * 10)
            (root / "debug.swift").write_bytes(b"fixture only")
            report = census(root)
            self.assertEqual(report, census(root))
            self.assertEqual(report["duplicateLogicalBytes"], 2800000)
            self.assertEqual(report["reviewFlaggedFiles"], 1)
            self.assertFalse(report["actualIPA"])
            # Only this isolated tiny test writes a generic fixture ZIP,
            # outside the staged directory. Never writes a game IPA.
            fixture = Path(tmp) / "fixture.zip"
            with zipfile.ZipFile(fixture, "w") as z:
                for row in report["files"]:
                    method = (zipfile.ZIP_DEFLATED if row["modeledMethod"] == "deflate"
                              else zipfile.ZIP_STORED)
                    z.write(root / row["path"], report["prefix"] + row["path"],
                            compress_type=method, compresslevel=6)
            self.assertEqual(fixture.stat().st_size,
                             report["modeledZIP"]["archiveBytes"])
            with zipfile.ZipFile(fixture) as z:
                for row in report["files"]:
                    data = z.read(report["prefix"] + row["path"])
                    self.assertEqual(hashlib.sha256(data).hexdigest(), row["sha256"])

    def test_reject_links_empty_and_changed_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "stage"
            root.mkdir()
            with self.assertRaises(ValueError):
                census(root)
            file = root / "a"
            file.write_bytes(b"a")
            old = discover(root)[0][1]
            file.write_bytes(b"bb")
            with self.assertRaises(ValueError):
                measure(root, "a", old, 6)
            (root / "link").symlink_to(file)
            with self.assertRaises(ValueError):
                census(root)
            (root / "link").unlink()
            (root / "dirlink").symlink_to(root, target_is_directory=True)
            with self.assertRaises(ValueError):
                census(root)

    def test_prefix_and_zip64_metadata(self):
        row = dict(path="a", modeledPayloadBytes=ZIP32_LIMIT,
                   logicalBytes=ZIP32_LIMIT)
        model = zip_model([row], "Payload/NYC.app/")
        self.assertTrue(model["zip64"])
        self.assertEqual(model["endBytes"], 98)
        self.assertEqual(model["archiveBytes"], row["modeledMemberBytes"] + 98)
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ValueError):
                census(tmp, prefix="../")
            with self.assertRaises(ValueError):
                census(tmp, level=10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--level", type=int, default=6)
    parser.add_argument("--prefix", default="Payload/NYC.app/")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        require(args.root is None and args.output is None, "fixture mode only")
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(Fixtures)
        raise SystemExit(0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1)
    require(args.root is not None and args.output is not None,
            "root and external --output required")
    root = checked_root(args.root).resolve()
    output = args.output.absolute()
    require(not output.resolve().is_relative_to(root), "output must be outside input")
    require(not output.exists() and not output.is_symlink(), "output already exists")
    report = census(root, args.level, args.prefix)
    # Exclusive output prevents overwriting another evidence receipt.
    with output.open("x", encoding="utf-8") as stream:
        json.dump(report, stream, ensure_ascii=False, sort_keys=True, indent=2)
        stream.write("\n")
    print(json.dumps({k: report[k] for k in (
        "inputFiles", "logicalBytes", "modeledZIP", "modeledBelowTarget",
        "duplicateLogicalBytes", "inputIdentitySHA256", "actualIPA")}, sort_keys=True))


if __name__ == "__main__":
    main()
