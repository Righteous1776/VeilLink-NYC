#!/usr/bin/env python3
"""S1/S4: reconcile exact package inputs across independently built scopes.

No package is assembled. The primary app supplies its exact member census.
A supplemental same-source app can add only NativeWorld resources. The
historical retained artifact mode measures original resources directly, not
old executables, and explicitly cannot prove current complete dependencies.
Conflicts stay visible and prevent a combined archive claim.
"""
from __future__ import annotations
import argparse
from collections import defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import stat
import tarfile
import zipfile
import zlib

def load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name+".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

c = load("audit-v15-release-inputs")
p = load("v15-release-provenance")
j = load("v15-release-inventory-join")
SCHEMA = "nyc-v15-resource-closure-model.v1"
PREFIX = "Payload/VeilLinkNYC.app/"
NATIVE = "NativeWorld/"
LIMIT = 2 * 1024**3
MEMBER_LIMIT = 512 * 1024**2
MAX_MEMBERS = 20000
# Each entry is a known compiled/runtime lookup family, not a blanket
# assertion that every optional renderer or historical candidate is shipped.
LOOKUPS = {
    "primary-geography": tuple(name+ext for name in (
        "world-lines", "world-massing", "world-skyline", "world-static",
        "world-scenery", "world-terrain", "world-boroughs", "world-street")
        for ext in (".bin", ".index.json")),
    "v14-world-actors": ("actors.index.json", "person-mesh.bin", "sedan.bin",
                         "bus.bin", "taxi.bin", "world-tree-sites.json"),
    "v14-world-materials": ("V14Environment/",),
    "v14-authored-vehicles": ("V14SedanPilot/", "V14VehicleLOD2/",
                               "V14TrafficLOD2/", "V14MobilityPilot/"),
    "v14-optional-audio-motion": ("V14StreetAudio/", "V14Motion/"),
    "v15-regional-candidate": ("V15RegionalCandidate/",),
    "v15-road-candidate": ("V15RoadRuntime/",),
    "v15-retail-aid-care-civic": ("V15RetailProps/", "V15AidProps/",
                                  "V15CareProps/", "V15CivicProps/"),
    "v15-walker": ("V15Walker/",),
    "v15-aerospace": ("V15AerospacePreview/", "V15AerospaceExhibits/"),
    "v15-parking": ("V15ParkingMetal/",),
    "v15-transport-import": ("V15TransportRuntime/",),
}

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def pin(value):
    return hashlib.sha256(p.canonical(value)).hexdigest()

def file_hash(path):
    path = Path(path)
    st = path.lstat()
    require(stat.S_ISREG(st.st_mode) and not path.is_symlink()
            and 0 < st.st_size <= LIMIT, "invalid archive")
    return p.read_file_hash(path, p.stamp(st))

def load_app(directory, source, census_pin, provenance_pin):
    directory = Path(directory)
    census = p.read_json(directory/"base-size.json")
    provenance = p.read_json(directory/"base-provenance.json")
    joined = p.read_json(directory/"base-joined.json")
    require(provenance.get("sourceBinding") == "embedded-match"
            and provenance.get("bundle", {}).get("embeddedSourceCommit") == source
            and provenance.get("bundle", {}).get("platform") == "iPhoneSimulator",
            "wrong app source/platform")
    combined = j.join(census, provenance, census_pin, provenance_pin, source)
    require(combined == joined, "joined receipt mismatch")
    require(census.get("prefix") == PREFIX and census.get("compressionLevel") == 6,
            "incompatible compression method")
    return census, {"kind":"actual-simulator-app", "sourceCommit":source,
                    "censusSHA256":census_pin, "provenanceSHA256":provenance_pin,
                    "zlibVersion":census["zlibVersion"]}

def measure(stream, size, relative, sink=None):
    require(0 <= size <= MEMBER_LIMIT, "member extent")
    digest = hashlib.sha256()
    encoder = zlib.compressobj(6, zlib.DEFLATED, -15)
    actual = payload = 0
    while data := stream.read(1024*1024):
        actual += len(data)
        require(actual <= size, "expanded beyond declared extent")
        digest.update(data)
        if sink is not None:
            sink.write(data)
        payload += len(encoder.compress(data))
    payload += len(encoder.flush())
    require(actual == size, "truncated retained member")
    return dict(path=relative, logicalBytes=actual, sha256=digest.hexdigest(),
                deflateBytes=payload, modeledPayloadBytes=min(actual,payload),
                modeledMethod="deflate" if payload < actual else "store",
                category=c.classify(relative), reviewFlags=c.review_flags(relative))

def retained_archive(path, archive_sha, source, destination=None):
    require(p.digest(archive_sha) and p.digest(source,40), "retained source pins")
    require(file_hash(path)==archive_sha, "retained ZIP digest")
    rows, names, total, archive_total = [], set(), 0, 0
    with zipfile.ZipFile(path) as archive:
        infos = archive.infolist()
        require(len(infos)==1 and infos[0].filename=="V8SimulatorApp.tar.gz"
                and not infos[0].flag_bits & 1 and 0 < infos[0].file_size <= LIMIT
                and stat.S_IFMT(infos[0].external_attr >> 16) in (0,stat.S_IFREG),
                "retained archive envelope")
        with archive.open(infos[0]) as compressed, tarfile.open(fileobj=compressed,mode="r|gz") as tar:
            for entry in tar:
                # Reject traversal anywhere, but never read the old app executable.
                name = entry.name.rstrip("/")
                folded = p.normalized_path(name)
                require(folded not in names, "duplicate/colliding retained path")
                names.add(folded)
                archive_total += entry.size
                require(len(names) <= MAX_MEMBERS and 0 <= entry.size <= MEMBER_LIMIT
                        and archive_total <= LIMIT, "archive member/expanded bound")
                if not name.startswith("VeilLinkNYC.app/NativeWorld/"):
                    continue
                if entry.isdir():
                    continue
                require(entry.isfile() and 0 <= entry.size <= MEMBER_LIMIT,
                        "nonregular retained resource")
                total += entry.size
                require(total <= LIMIT, "expanded retained resource bound")
                relative = name.removeprefix("VeilLinkNYC.app/")
                with tar.extractfile(entry) as member:
                    if destination is None:
                        rows.append(measure(member, entry.size, relative))
                    else:
                        output = destination / relative.removeprefix(NATIVE)
                        output.parent.mkdir(parents=True, exist_ok=True)
                        with output.open("xb") as sink:
                            rows.append(measure(member, entry.size, relative, sink))
    require(rows, "no retained world resources")
    return {"files":rows,"compressionLevel":6,"prefix":PREFIX,
            "zlibVersion":zlib.ZLIB_RUNTIME_VERSION}, {
                "kind":"historical-retained-world-archive",
                "sourceCommit":source, "archiveSHA256":archive_sha,
                "zlibVersion":zlib.ZLIB_RUNTIME_VERSION}

def checked(rows):
    result, folded = {}, set()
    prefixes = {}
    for row in rows:
        name = row["path"]
        key = p.normalized_path(name)
        require(key not in folded, "duplicate/colliding member")
        folded.add(key)
        parts = name.split("/")
        for i in range(1,len(parts)+1):
            prefix = "/".join(parts[:i])
            identity = p.normalized_path(prefix)
            require(identity not in prefixes or prefixes[identity] == prefix,
                    "case/Unicode parent collision")
            prefixes[identity] = prefix
        require(type(row["logicalBytes"]) is int and 0 <= row["logicalBytes"] <= LIMIT
                and p.digest(row["sha256"]) and type(row["modeledPayloadBytes"]) is int
                and 0 <= row["modeledPayloadBytes"] <= row["logicalBytes"],
                "invalid measured member")
        result[name] = dict(row)
    for name in result:
        parts=name.split("/")
        require(not any("/".join(parts[:i]) in result for i in range(1,len(parts))),
                "file/directory conflict")
    return result

def coverage(rows):
    names = tuple(name.removeprefix(NATIVE) for name in rows if name.startswith(NATIVE))
    result = {}
    for group, selectors in LOOKUPS.items():
        matches = {s: sum(n.startswith(s) if s.endswith("/") else n == s
                          for n in names) for s in selectors}
        result[group] = dict(matches=matches, present=all(matches.values()),
                             missing=[s for s,n in matches.items() if n==0])
    return result

def compare(base, supplement, base_receipt, supplemental_receipt):
    require(base["prefix"]==supplement["prefix"]==PREFIX and
            base["compressionLevel"]==supplement["compressionLevel"]==6,
            "ZIP method mismatch")
    a = checked(base["files"])
    b = checked([row for row in supplement["files"] if row["path"].startswith(NATIVE)])
    require(a and b, "empty resource input")
    folded = {p.normalized_path(name):name for name in a}
    conflicts, identical, added = [], [], []
    for name,row in sorted(b.items()):
        other = folded.get(p.normalized_path(name))
        if other is None:
            added.append(name)
            continue
        if other != name or (a[other]["logicalBytes"],a[other]["sha256"]) != (
                row["logicalBytes"],row["sha256"]):
            conflicts.append(dict(path=name,basePath=other,
                                  baseSHA256=a[other]["sha256"],otherSHA256=row["sha256"]))
        else:
            identical.append(name)
    union = dict(a)
    union.update((name,b[name]) for name in added)
    # Cross-input parent conflicts fail rather than silently selecting a spelling.
    if not conflicts:
        checked(list(union.values()))
    roots = defaultdict(lambda: {"members":0,"logicalBytes":0,"modeledMemberBytes":0})
    model = None
    if not conflicts:
        model = c.zip_model([union[name] for name in sorted(union)],PREFIX)
        for name,row in union.items():
            parts = name.split("/")
            root = "/".join(parts[:2]) if name.startswith(NATIVE) and len(parts)>2 else parts[0]
            roots[root]["members"] += 1
            roots[root]["logicalBytes"] += row["logicalBytes"]
            roots[root]["modeledMemberBytes"] += row["modeledMemberBytes"]
    return dict(schema=SCHEMA, primary=base_receipt,supplement=supplemental_receipt,
                sameSource=(base_receipt["sourceCommit"]==supplemental_receipt["sourceCommit"]
                            and supplemental_receipt["kind"]=="actual-simulator-app"),
                sameZlib=base_receipt["zlibVersion"]==supplemental_receipt["zlibVersion"],
                primaryMembers=len(a),supplementalNativeMembers=len(b),
                identicalMembers=identical,additionalMembers=added,conflicts=conflicts,
                additionalLogicalBytes=sum(b[name]["logicalBytes"] for name in added),
                baseCoverage=coverage(a),combinedCoverage=coverage(union) if not conflicts else None,
                modeledUnionMemberCount=len(union) if not conflicts else None,
                modeledUnionLogicalBytes=sum(r["logicalBytes"] for r in union.values()) if not conflicts else None,
                modeledZIP=model,modeledRoots=dict(sorted(roots.items())),
                targetBytes=c.TARGET,modeledMarginBytes=c.TARGET-model["archiveBytes"] if model else None,
                primaryAndSupplementaryAppsActuallyCombined=False,
                dependencyClosureAccepted=False,noticeLicenseComplete=False,
                actualIPA=False,releaseAccepted=False,
                scope="measured union of distinct resource inputs; not a complete built app or release gate")

def main():
    q = argparse.ArgumentParser(description=__doc__)
    q.add_argument("--base",type=Path,required=True)
    q.add_argument("--source",required=True)
    q.add_argument("--base-census-sha",required=True)
    q.add_argument("--base-provenance-sha",required=True)
    group=q.add_mutually_exclusive_group(required=True)
    group.add_argument("--other-app",type=Path)
    group.add_argument("--retained-world-zip",type=Path)
    q.add_argument("--other-census-sha")
    q.add_argument("--other-provenance-sha")
    q.add_argument("--retained-archive-sha")
    q.add_argument("--retained-source")
    q.add_argument("--output",type=Path,required=True)
    args=q.parse_args()
    base,receipt=load_app(args.base,args.source,args.base_census_sha,args.base_provenance_sha)
    if args.other_app:
        other,other_receipt=load_app(args.other_app,args.source,args.other_census_sha,args.other_provenance_sha)
    else:
        other,other_receipt=retained_archive(args.retained_world_zip,args.retained_archive_sha,args.retained_source)
    result=compare(base,other,receipt,other_receipt)
    with args.output.open("x",encoding="utf-8") as stream:
        json.dump(result,stream,sort_keys=True,indent=2)
        stream.write("\n")
    print(json.dumps({k:result[k] for k in ("primaryMembers","supplementalNativeMembers",
          "additionalLogicalBytes","modeledUnionMemberCount","modeledZIP","modeledMarginBytes",
          "conflicts","sameSource","sameZlib")},sort_keys=True))

if __name__=="__main__":
    main()
