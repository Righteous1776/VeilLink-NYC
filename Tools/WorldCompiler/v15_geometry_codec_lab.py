#!/usr/bin/env python3
"""Experimental lossless geometry prediction, isolated from production NYCRPG01.

All transforms preserve original page length, header, record order and bit
patterns. Benchmarks read the retained authenticated compact pages; neither
the current format nor any game asset is modified. No runtime decoder or
IPA is produced. LZMA is a research-only comparison, not an iOS dependency.
"""
from __future__ import annotations

import argparse
from array import array
from collections import Counter
import hashlib
import json
import lzma
from pathlib import Path
import struct
import sys
import time
import zlib

import v15_regional_page_storage as base
from v15_regional_terrain_storage import open_terrain

SCHEMA = "nyc-v15-geometry-codec-experiment.v1"
DELTA, XOR, INDEX_DELTA = "word-delta", "word-xor", "index-delta"
PREDICTORS = (DELTA, XOR, INDEX_DELTA)
METHODS = ("baseline", "delta-deflate", "xor-deflate", "index-deflate",
           "transpose-deflate9", "delta-deflate9", "transpose-lzma", "delta-lzma")
MAX_LZMA_MEMORY = 64 * 1024 * 1024
MAX_SAMPLE = 512


def words(data, width):
    values = array("H" if width == 2 else "I")
    if values.itemsize != width or len(data) % width:
        raise ValueError("word width")
    values.frombytes(data)
    if sys.byteorder != "little":
        values.byteswap()
    return values


def word_bytes(values):
    if sys.byteorder == "little":
        return values.tobytes()
    copy = array(values.typecode, values)
    copy.byteswap()
    return copy.tobytes()


def fields(data):
    """Explicit word layout, no interpretation as floating-point numbers."""
    header, sections = base.layout(data)
    road = data[:8] == b"NYCFC001"
    widths = (4, 2, 4, 2) if road else (4, 4)
    result = []
    for index, ((start, end, count, stride), width) in enumerate(zip(sections, widths)):
        base.need(stride % width == 0, "field layout")
        for field in range(0, stride, width):
            # For index-only mode retain the other words without prediction.
            result.append((start, end, count, stride, field, width, index == 1))
    return header, result


def predict(data, mode):
    base.need(mode in PREDICTORS, "prediction mode")
    header, layout = fields(data)
    out = bytearray(data[:header])
    for start, end, count, stride, field, width, is_index in layout:
        section = data[start:end]
        raw = bytearray(count * width)
        for byte in range(width):
            raw[byte::width] = section[field+byte::stride]
        values = words(raw, width)
        active = mode != INDEX_DELTA or is_index
        previous = 0
        mask = (1 << (width * 8)) - 1
        if active:
            for i, value in enumerate(values):
                values[i] = value ^ previous if mode == XOR else (value - previous) & mask
                previous = value
        raw = word_bytes(values)
        for byte in range(width):
            out.extend(raw[byte::width])
    base.need(len(out) == len(data), "prediction length")
    return bytes(out)


def restore(data, mode):
    base.need(mode in PREDICTORS, "prediction mode")
    header, layout = fields(data)
    out = bytearray(len(data))
    out[:header] = data[:header]
    cursor = header
    for start, end, count, stride, field, width, is_index in layout:
        raw = bytearray(count * width)
        for byte in range(width):
            raw[byte::width] = data[cursor:cursor+count]
            cursor += count
        values = words(raw, width)
        active = mode != INDEX_DELTA or is_index
        previous = 0
        mask = (1 << (width * 8)) - 1
        if active:
            for i, value in enumerate(values):
                previous = value ^ previous if mode == XOR else (previous + value) & mask
                values[i] = previous
        raw = word_bytes(values)
        for byte in range(width):
            out[start+field+byte:end:stride] = raw[byte::width]
    base.need(cursor == len(data), "inverse extent")
    return bytes(out)


def deflate(data, level):
    encoder = zlib.compressobj(level, zlib.DEFLATED, -15)
    return encoder.compress(data) + encoder.flush()


def exact_deflate(data, size):
    decoder = zlib.decompressobj(-15)
    out = decoder.decompress(data, size+1)
    base.need(len(out) == size and decoder.eof and not decoder.unconsumed_tail
              and not decoder.unused_data, "exact research DEFLATE frame")
    return out


def exact_lzma(data, size):
    decoder = lzma.LZMADecompressor(format=lzma.FORMAT_XZ, memlimit=MAX_LZMA_MEMORY)
    out = decoder.decompress(data, max_length=size+1)
    base.need(len(out) == size and decoder.eof and not decoder.unused_data,
              "exact research XZ frame")
    return out


def encode_candidates(raw, baseline_payload, baseline_mode, include_lzma=True):
    """Return only verified alternatives, preserving baseline as a fallback."""
    base.need(base.decode(baseline_mode, baseline_payload, len(raw)) == raw,
              "baseline roundtrip")
    results = {"baseline": (baseline_payload, 0.0, 0.0)}
    transformed = {}
    for mode in PREDICTORS:
        t0 = time.perf_counter()
        payload = predict(raw, mode)
        transformed[mode] = (payload, time.perf_counter()-t0)
    t0 = time.perf_counter()
    transposed = base.transpose(raw)
    transformed["transpose"] = (transposed, time.perf_counter()-t0)
    specs = [
        ("delta-deflate", DELTA, 6, False),
        ("xor-deflate", XOR, 6, False),
        ("index-deflate", INDEX_DELTA, 6, False),
        ("transpose-deflate9", "transpose", 9, False),
        ("delta-deflate9", DELTA, 9, False),
    ]
    if include_lzma:
        specs += [("transpose-lzma", "transpose", 6, True),
                  ("delta-lzma", DELTA, 6, True)]
    for name, mode, level, use_xz in specs:
        data, transform_time = transformed[mode]
        t0 = time.perf_counter()
        payload = (lzma.compress(data, format=lzma.FORMAT_XZ, preset=level)
                   if use_xz else deflate(data, level))
        encode_time = transform_time + time.perf_counter()-t0
        t0 = time.perf_counter()
        recovered = exact_lzma(payload, len(raw)) if use_xz else exact_deflate(payload, len(raw))
        result = base.untranspose(recovered) if mode == "transpose" else restore(recovered, mode)
        decode_time = time.perf_counter()-t0
        base.need(result == raw, "experimental codec replay: "+name)
        results[name] = (payload, encode_time, decode_time)
    return results


def sample_indices(pages, count):
    """Deterministic equally populated strata in logical-page size order.

    Both small and large pages are represented. All observations are
    individual page measurements, not a complete archive projection.
    """
    base.need(1 <= count <= MAX_SAMPLE and pages, "sample bounds")
    ordered = sorted(range(len(pages)), key=lambda i: (pages[i].size, i))
    n = min(count, len(ordered))
    return sorted(ordered[((2*i+1)*len(ordered))//(2*n)] for i in range(n))


def zip_member_payload(data):
    return min(len(data), len(deflate(data, 6)))


def summarize(rows, scope):
    base.need(rows, "no observations")
    baseline = sum(row["baselineBytes"] for row in rows)
    logical = sum(row["logicalBytes"] for row in rows)
    selected = sum(row["bestDeflateBytes"] for row in rows)
    research = sum(row["bestResearchBytes"] for row in rows)
    by_method = {}
    for name in rows[0]["methods"]:
        values = [row["methods"][name] for row in rows]
        by_method[name] = dict(
            bytes=sum(v["bytes"] for v in values),
            individuallyZippedBytes=sum(v["individuallyZippedBytes"] for v in values),
            encodeSeconds=sum(v["encodeSeconds"] for v in values),
            decodeSeconds=sum(v["decodeSeconds"] for v in values),
            wins=sum(row["bestResearchMethod"] == name for row in rows),
        )
    return dict(schema=SCHEMA, scope=scope, sampledPages=len(rows),
                sampledLogicalBytes=logical, baselineStoredBytes=baseline,
                bestDeflateStoredBytes=selected, bestResearchStoredBytes=research,
                bestDeflateSavingsBytes=baseline-selected,
                bestResearchSavingsBytes=baseline-research,
                bestDeflateSavingsFraction=(baseline-selected)/baseline,
                bestResearchSavingsFraction=(baseline-research)/baseline,
                deflateChoices=dict(Counter(row["bestDeflateMethod"] for row in rows)),
                researchChoices=dict(Counter(row["bestResearchMethod"] for row in rows)),
                methods=by_method, originalPageHashesVerified=True,
                completeArchiveMeasured=False, nativeDecoderQualified=False,
                actualIPA=False, releaseAccepted=False, runtimeQualifiedCells=[])


def measure(source, count, all_pages=False, include_lzma=True):
    reader = base.Reader(source.root/source.payload_name, source)
    selected = range(len(source.pages)) if all_pages else sample_indices(source.pages, count)
    rows = []
    with reader.path.open("rb") as stream:
        for i in selected:
            page = source.pages[i]
            raw = reader.read(stream, page)
            if reader.packed:
                stored = reader.rows[page.offset]
                stream.seek(stored.stored_offset)
                payload = base.read_exact(stream, stored.stored_size)
                mode = stored.mode
            else:
                payload, mode = raw, base.RAW
            choices = encode_candidates(raw, payload, mode, include_lzma)
            measured = {
                name: dict(bytes=len(data), individuallyZippedBytes=zip_member_payload(data),
                           encodeSeconds=enc, decodeSeconds=dec)
                for name, (data, enc, dec) in choices.items()
            }
            rank = lambda name: (measured[name]["bytes"], METHODS.index(name))
            best_deflate = min((name for name in choices if not name.endswith("-lzma")), key=rank)
            best_research = min(choices, key=rank)
            rows.append(dict(pageIndex=i, logicalOffset=page.offset,
                             logicalBytes=page.size, logicalSHA256=page.digest,
                             baselineBytes=len(payload),
                             bestDeflateBytes=measured[best_deflate]["bytes"],
                             bestResearchBytes=measured[best_research]["bytes"],
                             bestDeflateMethod=best_deflate, bestResearchMethod=best_research,
                             methods=measured))
            if len(rows)%32 == 0:
                print(f"GEOMETRY_CODEC_LAB {source.sector} verified={len(rows)}", flush=True)
    report = summarize(rows, "all-pages" if all_pages else "size-stratified-sample")
    report.update(sector=source.sector, sourceManifestSHA256=source.digest,
                  sourcePages=len(source.pages), sourceLogicalBytes=source.size,
                  baselineFileBytes=reader.size, includeLZMA=include_lzma,
                  platform=sys.platform, pythonVersion=sys.version.split()[0],
                  zlibVersion=zlib.ZLIB_RUNTIME_VERSION, rows=rows)
    return report


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("source", type=Path)
    p.add_argument("sector", choices=sorted(base.PINS)+["terrain"])
    p.add_argument("--samples", type=int, default=64)
    p.add_argument("--all", action="store_true")
    p.add_argument("--no-lzma", action="store_true")
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    base.need(1 <= a.samples <= MAX_SAMPLE, "sample count")
    base.need(not a.output.resolve().is_relative_to(a.source.resolve()), "external report required")
    base.need(not a.output.exists(), "output exists")
    source = (open_terrain(a.source, raw_payload=False) if a.sector == "terrain"
              else base.open_source(a.source, a.sector, raw_payload=False))
    result = measure(source, a.samples, a.all, not a.no_lzma)
    with a.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, indent=2, allow_nan=False)
        stream.write("\n")
    print(json.dumps({k:v for k,v in result.items() if k!="rows"}, sort_keys=True),
          flush=True)


if __name__ == "__main__":
    main()
