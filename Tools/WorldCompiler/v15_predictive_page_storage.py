#!/usr/bin/env python3
"""Opt-in NYCRPG02 candidate; independently replay every original page.

Version 02 retains the version-01 header/table lengths and existing modes:
0 raw, 1 raw DEFLATE, 2 byte-transposed DEFLATE. Adds:
3 word-delta + byte planes + raw DEFLATE
4 index-only word-delta + byte planes + raw DEFLATE
No LZMA dependency. No quantization or vertex reordering. The old reader
and artifacts remain available. If the new complete member does not
improve both stored and outer ZIP payload, retain version 01 unchanged.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile

import v15_regional_page_storage as base
import v15_geometry_codec_lab as lab
from v15_regional_terrain_storage import open_terrain

MAGIC = b"NYCRPG02"
DELTA, INDEX = 3, 4
SCHEMA = "nyc-v15-predictive-page-storage-candidate.v1"


def decode(mode, data, expected):
    if mode in (base.RAW, base.DEFLATE, base.TRANSPOSE):
        return base.decode(mode, data, expected)
    base.need(mode in (DELTA, INDEX) and 0 < len(data) < expected <= base.MAX_TERRAIN_PAGE,
              "predictive codec extent")
    return lab.restore(base.inflate(data, expected),
                       lab.DELTA if mode == DELTA else lab.INDEX_DELTA)


class Reader:
    """Version-aware candidate reader. No fallback on malformed V2 data."""
    def __init__(self, path, source):
        self.path = Path(path)
        self.source = source
        self.size = base.regular(self.path, base.MAX_LOGICAL)
        self.legacy = None
        self.rows = {}
        self.version = 0
        with self.path.open("rb") as stream:
            marker = stream.read(8)
            if self.size == source.size or marker == base.MAGIC:
                self.legacy = base.Reader(self.path, source)
                self.version = 1 if self.legacy.packed else 0
                self.rows = self.legacy.rows
                return
            base.need(marker == MAGIC and base.HEADER.size < self.size < source.size,
                      "predictive container identity")
            self.version = 2
            stream.seek(0)
            magic,total,count,stride,digest,reserved = base.HEADER.unpack(
                base.read_exact(stream,base.HEADER.size))
            base.need(magic == MAGIC and total == source.size and
                      count == len(source.pages) and 1 <= count <= base.MAX_PAGES and
                      stride == base.ENTRY.size and digest.hex() == source.digest and reserved == 0,
                      "predictive header")
            table = base.read_exact(stream,count*stride)
            cursor = base.HEADER.size+len(table)
            for page,row in zip(source.pages,base.ENTRY.iter_unpack(table)):
                logical,physical,size,stored,mode,reserved = row
                base.need(logical == page.offset and physical == cursor and size == page.size and
                          reserved == 0 and mode in (0,1,2,3,4) and
                          0 < stored <= size and (mode == base.RAW) == (stored == size) and
                          cursor+stored <= self.size,"predictive table")
                self.rows[logical]=base.StoredPage(logical,physical,size,stored,mode)
                cursor += stored
            base.need(cursor == self.size,"predictive file extent")

    def read(self,stream,page):
        if self.legacy is not None:
            return self.legacy.read(stream,page)
        row=self.rows.get(page.offset)
        base.need(row is not None and row.logical_size==page.size,"predictive page lookup")
        stream.seek(row.stored_offset)
        raw=decode(row.mode,base.read_exact(stream,row.stored_size),page.size)
        page.validate(raw)
        return raw


def select(raw, baseline, mode):
    """The exact existing stored page wins ties; new modes never expand it."""
    base.need(base.decode(mode,baseline,len(raw))==raw,"source transport replay")
    delta=lab.predict(raw,lab.DELTA)
    index=lab.predict(raw,lab.INDEX_DELTA)
    options=[
        (mode,baseline),
        (DELTA,lab.deflate(delta,9)),
        (INDEX,lab.deflate(index,6)),
    ]
    choice=min(options,key=lambda entry:len(entry[1]))
    base.need(decode(choice[0],choice[1],len(raw))==raw,"chosen predictive replay")
    return choice


def verify(source, directory, baseline_reader=None):
    directory=Path(directory)
    for name,data in source.metadata:
        base.need(base.bounded(directory/name,len(data))==data,"changed source manifest")
    previous=baseline_reader or base.Reader(source.root/source.payload_name,source)
    candidate=Reader(directory/source.payload_name,source)
    counts=Counter()
    raw_hash=hashlib.sha256()
    new_hash=hashlib.sha256()
    maximum=0
    with previous.path.open("rb") as before,candidate.path.open("rb") as after:
        for page in source.pages:
            raw=previous.read(before,page)
            decoded=candidate.read(after,page)
            base.need(raw==decoded,"predictive exact forward replay")
            raw_hash.update(raw);new_hash.update(decoded)
            counts[candidate.rows[page.offset].mode if candidate.rows else base.RAW]+=1
            maximum=max(maximum,page.size)
        for page in reversed(source.pages):
            base.need(previous.read(before,page)==candidate.read(after,page),
                      "predictive exact reverse replay")
    base.need(raw_hash.digest()==new_hash.digest(),"complete logical identity")
    return dict(version=candidate.version,storedBytes=candidate.size,
                logicalBytes=source.size,logicalSHA256=raw_hash.hexdigest(),
                pages=len(source.pages),reverseReads=len(source.pages),
                modes={str(k):v for k,v in sorted(counts.items())},
                largestLogicalPage=maximum,originalPageHashesVerified=True)


def build(source,destination):
    destination=Path(destination)
    base.need(not destination.exists() and not destination.is_symlink(),"destination exists")
    base.need(not destination.resolve().is_relative_to(source.root.resolve()),"destination inside source")
    previous=base.Reader(source.root/source.payload_name,source)
    old_zip=base.zip_payload(previous.path)
    destination.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        stage=Path(tmp)/"candidate"
        stage.mkdir()
        for name,data in source.metadata:
            (stage/name).write_bytes(data)
        (stage/source.checksum_name).write_text(source.digest+"\n")
        candidate=stage/source.payload_name
        cursor=base.HEADER.size+len(source.pages)*base.ENTRY.size
        table=[]
        with previous.path.open("rb") as before,candidate.open("wb") as after:
            after.write(base.HEADER.pack(MAGIC,source.size,len(source.pages),
                                         base.ENTRY.size,bytes.fromhex(source.digest),0))
            after.write(bytes(len(source.pages)*base.ENTRY.size))
            for i,page in enumerate(source.pages):
                raw=previous.read(before,page)
                if previous.packed:
                    row=previous.rows[page.offset]
                    before.seek(row.stored_offset)
                    stored=base.read_exact(before,row.stored_size)
                    mode=row.mode
                else:
                    stored,mode=raw,base.RAW
                new_mode,payload=select(raw,stored,mode)
                table.append(base.StoredPage(page.offset,cursor,page.size,len(payload),new_mode))
                after.write(payload)
                cursor+=len(payload)
                if (i+1)%256==0:
                    print(f"PREDICTIVE_BUILD {source.sector} pages={i+1}",flush=True)
            after.seek(base.HEADER.size)
            for row in table:
                after.write(row.encode())
        attempted_bytes=candidate.stat().st_size
        attempted_zip=base.zip_payload(candidate)
        # New representations must improve both metrics; a regression
        # cannot become a shipped candidate even if disk size was reduced.
        fallback=attempted_bytes>=previous.size or attempted_zip>=old_zip
        if fallback:
            shutil.copyfile(previous.path,candidate)
        receipt=verify(source,stage,previous)
        new_zip=base.zip_payload(candidate)
        base.need(receipt["storedBytes"]<=previous.size and new_zip<=old_zip,
                  "no size regression")
        receipt.update(schema=SCHEMA,sector=source.sector,
                       sourceManifestSHA256=source.digest,
                       previousStoredBytes=previous.size,previousZIPPayloadBytes=old_zip,
                       attemptedStoredBytes=attempted_bytes,attemptedZIPPayloadBytes=attempted_zip,
                       newZIPPayloadBytes=new_zip,fallbackToPrevious=fallback,
                       storedSavingsBytes=previous.size-receipt["storedBytes"],
                       archiveSavingsBytes=old_zip-new_zip,
                       nativeDecoderQualified=False,runtimeQualifiedCells=[],
                       actualIPA=False,releaseAccepted=False)
        (stage/"predictive-receipt.json").write_text(json.dumps(receipt,indent=2,sort_keys=True)+"\n")
        os.rename(stage,destination)
    return receipt


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("destination",type=Path)
    parser.add_argument("sector",choices=sorted(base.PINS)+["terrain"])
    parser.add_argument("--verify-only",action="store_true")
    a=parser.parse_args()
    source=(open_terrain(a.source,raw_payload=False) if a.sector=="terrain" else
            base.open_source(a.source,a.sector,raw_payload=False))
    result=verify(source,a.destination) if a.verify_only else build(source,a.destination)
    print(json.dumps(result,sort_keys=True),flush=True)


if __name__=="__main__":
    main()
