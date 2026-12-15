#!/usr/bin/env python3
"""Read-only V15 app provenance, ABI and distribution verification.

No signing, stripping, packaging, upload, credential access or mutation.
An unsigned/simulator bundle cannot qualify signed device distribution.
A provenance receipt is not a signature: trust the expected source and
receipt digest from an independent, authorized release record.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import struct
import subprocess
import tempfile
import unicodedata

SCHEMA = "nyc-v15-app-provenance.v1"
MAX_PLIST = 2 * 1024 * 1024
MAX_COMMANDS = 32 * 1024 * 1024
MAX_FILES = 100_000
CHUNK = 1024 * 1024
CPU_ARM64 = 0x0100000C
CPU_X86_64 = 0x01000007
LC_UUID = 0x1B
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
LC_CODE_SIGNATURE = 0x1D
PLAT_IOS = 2
PLAT_IOS_SIM = 7


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(value, length=64):
    return isinstance(value, str) and len(value) == length and all(
        c in "0123456789abcdef" for c in value)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode("utf-8")


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key")
        result[key] = value
    return result


def read_json(path, limit=64*1024*1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= limit, "JSON extent")
    def bad(value):
        raise ValueError("non-finite JSON: " + value)
    return json.loads(path.read_bytes(), object_pairs_hook=unique,
                      parse_constant=bad)


def normalized_path(name):
    require(isinstance(name, str) and 0 < len(name.encode("utf-8")) <= 4096,
            "path extent")
    require(not name.startswith("/") and "\\" not in name and
            not any(ord(c) < 32 or ord(c) == 127 for c in name) and
            all(p not in ("", ".", "..") for p in name.split("/")),
            "ambiguous relative path")
    return unicodedata.normalize("NFC", name).casefold()


def stamp(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_size,
            info.st_mtime_ns, info.st_ctime_ns)


def enumerate_files(root):
    root = Path(root)
    require(stat.S_ISDIR(root.lstat().st_mode) and not root.is_symlink(),
            "bundle must be a real directory")
    names, found = set(), []
    def on_error(error):
        raise error
    for directory, dirs, files in os.walk(root, followlinks=False, onerror=on_error):
        dirs.sort()
        files.sort()
        for name in dirs + files:
            path = Path(directory)/name
            rel = path.relative_to(root).as_posix()
            folded = normalized_path(rel)
            require(folded not in names, "case/Unicode path collision: " + rel)
            names.add(folded)
            info = path.lstat()
            require(stat.S_ISDIR(info.st_mode) if name in dirs else stat.S_ISREG(info.st_mode),
                    "unsupported bundle entry: " + rel)
            if name in files:
                found.append((rel, stamp(info)))
                require(len(found) <= MAX_FILES, "bundle file limit")
    require(found, "empty bundle")
    return sorted(found)


def read_file_hash(path, expected):
    hasher = hashlib.sha256()
    count = 0
    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    with os.fdopen(fd, "rb") as stream:
        require(stamp(os.fstat(stream.fileno())) == expected, "member changed before read")
        while data := stream.read(CHUNK):
            hasher.update(data)
            count += len(data)
        require(stamp(os.fstat(stream.fileno())) == expected, "member changed during read")
    require(count == expected[3] and stamp(path.lstat()) == expected,
            "member changed after read")
    return hasher.hexdigest()


def inventory(root):
    root = Path(root)
    before = enumerate_files(root)
    rows = []
    for rel, expected in before:
        rows.append(dict(path=rel, bytes=expected[3],
                         mode=stat.S_IMODE(expected[2]),
                         sha256=read_file_hash(root/rel, expected)))
    require(enumerate_files(root) == before, "bundle changed during inventory")
    return rows


def bounded_plist(path):
    path = Path(path)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= MAX_PLIST,
            "plist extent")
    result = plistlib.loads(path.read_bytes())
    require(isinstance(result, dict), "plist dictionary")
    return result


def read_at(stream, offset, length, total):
    require(0 <= offset <= total and 0 <= length <= total-offset and
            length <= MAX_COMMANDS, "bounded binary read")
    stream.seek(offset)
    data = stream.read(length)
    require(len(data) == length, "short binary read")
    return data


def thin_image(stream, offset, length, total):
    header = read_at(stream, offset, 32, total)
    magic = header[:4]
    require(magic in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf"), "Mach-O 64 ABI")
    endian = "<" if magic[0] == 0xcf else ">"
    _, cpu, subtype, filetype, count, size, flags, reserved = struct.unpack(
        endian+"8I", header)
    require(cpu in (CPU_ARM64, CPU_X86_64) and count <= 65536 and
            size <= MAX_COMMANDS and size <= length-32 and count*8 <= size,
            "Mach-O header bounds")
    commands = read_at(stream, offset+32, size, total)
    pos = 0
    uuid = None
    platform = None
    minimum = None
    signature = None
    for _ in range(count):
        require(pos+8 <= size, "load command header")
        kind, extent = struct.unpack_from(endian+"II", commands, pos)
        require(extent >= 8 and extent % 8 == 0 and extent <= size-pos,
                "load command extent")
        if kind == LC_UUID:
            require(extent == 24 and uuid is None, "UUID command")
            raw = commands[pos+8:pos+24]
            require(any(raw), "zero UUID")
            uuid = raw.hex()
        elif kind == LC_BUILD_VERSION:
            require(extent >= 24 and platform is None, "build version command")
            platform, minimum, sdk, tools = struct.unpack_from(endian+"4I", commands, pos+8)
            require(tools <= 64 and extent == 24+tools*8, "build tools extent")
        elif kind == LC_VERSION_MIN_IPHONEOS:
            require(extent == 16 and platform is None, "legacy version command")
            minimum, sdk = struct.unpack_from(endian+"2I", commands, pos+8)
            platform = PLAT_IOS if cpu == CPU_ARM64 else PLAT_IOS_SIM
        elif kind == LC_CODE_SIGNATURE:
            require(extent == 16 and signature is None, "signature command")
            start, span = struct.unpack_from(endian+"II", commands, pos+8)
            require(span > 0 and start >= 32+size and start <= length and
                    span <= length-start, "signature extent")
            signature = dict(offset=start, bytes=span)
        pos += extent
    require(pos == size and uuid is not None, "load command census or missing UUID")
    return dict(cpu=cpu, subtype=subtype, filetype=filetype, uuid=uuid,
                platform=platform, minimumOS=minimum, signatureBlob=signature)


def macho(path):
    """Inspect thin/fat 64-bit Mach-O load commands without loading code."""
    path = Path(path)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_size >= 32, "Mach-O extent")
    total = info.st_size
    with path.open("rb") as stream:
        magic = read_at(stream, 0, 4, total)
        if magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf",
                     b"\xbe\xba\xfe\xca", b"\xbf\xba\xfe\xca"):
            endian = ">" if magic[0] == 0xca else "<"
            wide = magic in (b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca")
            count, = struct.unpack(endian+"I", read_at(stream, 4, 4, total))
            require(1 <= count <= 32, "fat architecture count")
            stride = 32 if wide else 20
            table = read_at(stream, 8, count*stride, total)
            spans, result = [], []
            for i in range(count):
                if wide:
                    cpu, sub, offset, length, align, reserved = struct.unpack_from(
                        endian+"IIQQII", table, i*stride)
                    require(reserved == 0, "fat reserved")
                else:
                    cpu, sub, offset, length, align = struct.unpack_from(
                        endian+"5I", table, i*stride)
                require(align <= 30 and offset >= 8+len(table) and
                        offset % (1<<align) == 0 and length >= 32 and
                        offset <= total and length <= total-offset, "fat slice bounds")
                image = thin_image(stream, offset, length, total)
                require((cpu, sub) == (image["cpu"], image["subtype"]), "fat slice identity")
                spans.append((offset, offset+length))
                result.append(image)
            spans.sort()
            require(all(a[1] <= b[0] for a,b in zip(spans, spans[1:])),
                    "overlapping fat slices")
        else:
            result = [thin_image(stream, 0, total, total)]
    require(len({(a["cpu"],a["subtype"]) for a in result}) == len(result),
            "duplicate binary architecture")
    require(stamp(path.lstat()) == stamp(info), "binary changed during inspection")
    return sorted(result, key=lambda a:(a["cpu"],a["subtype"]))


def app_info(root):
    info = bounded_plist(root/"Info.plist")
    identifier = info.get("CFBundleIdentifier")
    executable = info.get("CFBundleExecutable")
    require(isinstance(identifier,str) and re.fullmatch(r"[A-Za-z0-9.-]{1,255}",identifier),
            "bundle identifier")
    require(isinstance(executable,str) and PurePosixPath(executable).name == executable,
            "executable name")
    normalized_path(executable)
    require("/" not in executable and executable not in (".",".."), "executable path")
    version = info.get("CFBundleShortVersionString")
    build = info.get("CFBundleVersion")
    require(isinstance(version,str) and isinstance(build,str) and version and build,
            "bundle version")
    platform = info.get("CFBundleSupportedPlatforms")
    require(isinstance(platform,list) and len(platform)==1 and
            platform[0] in ("iPhoneOS","iPhoneSimulator"), "bundle platform")
    return dict(identifier=identifier, executable=executable, version=version,
                build=build, platform=platform[0],
                minimumOS=info.get("MinimumOSVersion"),
                embeddedSourceCommit=info.get("NYCBuildCommit"))


def review_inventory(rows):
    result = []
    for row in rows:
        path = row["path"]
        parts = path.lower().split("/")
        leaf = parts[-1]
        if any(part in (".git","__pycache__","fixtures","tests") or
               part.endswith((".dsym",".xcresult")) for part in parts):
            result.append(dict(path=path, reason="diagnostic-or-development-content"))
        if leaf.endswith((".swift",".cpp",".mm",".h",".metal",".map")):
            result.append(dict(path=path, reason="source-or-debug-content"))
        if leaf.endswith((".p12",".pfx",".key",".pem")):
            result.append(dict(path=path, reason="credential-material-review"))
    return result


def uuid_set(images):
    return {(a["cpu"], a["subtype"], a["uuid"]) for a in images}


def dsym_check(root, app, images):
    root = Path(root)
    require(root.is_dir() and not root.is_symlink(), "external dSYM root")
    path = root/"Contents"/"Resources"/"DWARF"/app["executable"]
    symbols = macho(path)
    require(uuid_set(symbols) == uuid_set(images), "dSYM UUID mismatch")
    return dict(uuidMatch=True, slices=len(symbols), bundled=False)


def verify_apple_signature(root, *, runner=subprocess.run):
    """Use the platform verifier; do not infer trust from a load command."""
    require(os.path.isfile("/usr/bin/codesign"), "Apple codesign unavailable")
    verified = runner(["/usr/bin/codesign","--verify","--deep","--strict",
                       "--verbose=2",str(root)], capture_output=True, timeout=120,
                      check=False)
    require(verified.returncode == 0, "Apple bundle signature verification failed")
    displayed = runner(["/usr/bin/codesign","-d","--verbose=4",str(root)],
                       capture_output=True,timeout=30,check=False)
    require(displayed.returncode == 0, "Apple signature metadata unavailable")
    text = displayed.stderr.decode("utf-8","replace")
    team = re.search(r"(?m)^TeamIdentifier=([A-Z0-9]{10})$",text)
    # Do not label ad-hoc code as signed distribution.
    require(team is not None and "Signature=adhoc" not in text,
            "no non-ad-hoc team identity")
    return dict(appleStrictVerification=True, teamIdentifier=team.group(1))


def inspect(root, source_commit, *, dsym=None, require_signed=False, expected_team=None):
    require(digest(source_commit,40), "exact source commit required")
    require(not require_signed or (isinstance(expected_team,str) and
            re.fullmatch(r"[A-Z0-9]{10}",expected_team)), "expected signing team required")
    root = Path(root).absolute()
    rows = inventory(root)
    app = app_info(root)
    embedded = app["embeddedSourceCommit"]
    require(embedded is None or embedded == source_commit, "embedded build commit mismatch")
    binary = root/app["executable"]
    images = macho(binary)
    require(all(a["filetype"] == 2 for a in images), "app executable file type")
    target = PLAT_IOS if app["platform"] == "iPhoneOS" else PLAT_IOS_SIM
    require(all(a["platform"] == target for a in images), "binary platform mismatch")
    if target == PLAT_IOS:
        require(all(a["cpu"]==CPU_ARM64 for a in images), "non-ARM64 device binary")
    signature = None
    if require_signed:
        require(target == PLAT_IOS and embedded == source_commit, "device/source binding required")
        require(all(a["signatureBlob"] is not None for a in images), "missing signature load command")
        signature = verify_apple_signature(root)
        require(signature["teamIdentifier"] == expected_team, "signing team mismatch")
    symbols = None
    if dsym is not None:
        external = Path(dsym).resolve()
        require(not external.is_relative_to(root.resolve()), "dSYM must remain external")
        symbols = dsym_check(external, app, images)
    flags = review_inventory(rows)
    require(inventory(root) == rows, "bundle changed after binary/signature inspection")
    return dict(schema=SCHEMA, sourceCommit=source_commit,
                sourceBinding="embedded-match" if embedded else "caller-declared-only",
                bundle=app, images=images, memberCount=len(rows),
                logicalBytes=sum(r["bytes"] for r in rows),
                inventorySHA256=hashlib.sha256(canonical(rows)).hexdigest(), members=rows,
                reviewFlags=flags, signatureVerification=signature, externalDSYM=symbols,
                actualIPA=False, releaseAccepted=False,
                scope="read-only app provenance; not store approval or device qualification")


def verify_receipt(root, receipt, expected_sha, source_commit, **options):
    require(digest(expected_sha), "independent receipt SHA256 required")
    require(hashlib.sha256(canonical(receipt)).hexdigest()==expected_sha,
            "provenance receipt digest")
    require(receipt.get("schema")==SCHEMA and receipt.get("sourceCommit")==source_commit,
            "provenance source mismatch")
    observed = inspect(root,source_commit,**options)
    require(observed==receipt, "app provenance differs from pinned receipt")
    return observed


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("app",type=Path)
    p.add_argument("--source-commit",required=True)
    p.add_argument("--dsym",type=Path)
    p.add_argument("--require-signed",action="store_true")
    p.add_argument("--expected-team")
    p.add_argument("--output",type=Path)
    p.add_argument("--verify-receipt",type=Path)
    p.add_argument("--receipt-sha256")
    a=p.parse_args()
    options=dict(dsym=a.dsym,require_signed=a.require_signed,expected_team=a.expected_team)
    if a.verify_receipt:
        require(a.output is None and a.receipt_sha256 is not None, "verification mode")
        result=verify_receipt(a.app,read_json(a.verify_receipt),a.receipt_sha256,
                              a.source_commit,**options)
    else:
        require(a.output is not None and a.receipt_sha256 is None, "output mode")
        require(not a.output.resolve().is_relative_to(a.app.resolve()),"external receipt required")
        result=inspect(a.app,a.source_commit,**options)
        with a.output.open("x",encoding="utf-8") as f:
            json.dump(result,f,sort_keys=True,ensure_ascii=False,indent=2)
            f.write("\n")
    print(json.dumps(dict(receiptSHA256=hashlib.sha256(canonical(result)).hexdigest(),
                          memberCount=result["memberCount"],logicalBytes=result["logicalBytes"],
                          signatureVerified=result["signatureVerification"] is not None,
                          releaseAccepted=False),sort_keys=True))


if __name__=="__main__":
    main()
