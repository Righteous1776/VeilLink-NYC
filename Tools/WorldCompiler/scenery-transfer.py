"""Bounded browser-to-file transfer for scenery and terrain. No geometry changes."""
import json

FIELDS = ("triangles", "triangleMaterialIDs", "vertexAttributes")
STEP = 110_000
MAX_TRIANGLES = 1_000_000
SCENERY_MAX_TRIANGLES = 1_500_000

def transfer(page, target, *, progress=print, check_errors=lambda: None, kind="scenery"):
    if kind not in ("scenery", "terrain"):
        raise ValueError("unknown geometry capture kind")
    fields = FIELDS + (("triangleScopes",) if kind == "terrain" else ())
    tmp = target.with_suffix(target.suffix + ".tmp")
    try:
        generator = "nycCaptureScenery" if kind == "scenery" else "nycCaptureTerrain"
        meta = page.evaluate("""() => {
            globalThis.nativeSceneryCapture = globalThis.""" + generator + """();
            const meta = {...globalThis.nativeSceneryCapture}, lengths = {};
            for (const k of """ + json.dumps(fields) + """) {
                if (!Array.isArray(meta[k])) throw Error("missing capture array: "+k);
                lengths[k] = meta[k].length;
                delete meta[k];
            }
            return {meta,lengths};
        }""")
        check_errors()
        lengths = meta["lengths"]
        n = lengths["triangles"]
        progress("%s capture metadata: %s" % (kind.capitalize(),
                 json.dumps({"lengths": lengths, "stats": meta["meta"].get("stats")},
                            separators=(",", ":"), allow_nan=False)))
        if any(type(lengths.get(k)) is not int or lengths[k] < 0 for k in fields):
            raise ValueError(kind + " invalid capture length types")
        if n <= 0 or n % 11:
            raise ValueError("%s invalid triangle coordinates: %d" % (kind, n))
        count = n // 11
        if lengths["triangleMaterialIDs"] != count:
            raise ValueError("%s material ID mismatch: %d != %d" %
                             (kind, lengths["triangleMaterialIDs"], count))
        if lengths["vertexAttributes"] != count * 18:
            raise ValueError("%s vertex attribute mismatch: %d != %d" %
                             (kind, lengths["vertexAttributes"], count * 18))
        if kind == "terrain" and lengths["triangleScopes"] != count:
            raise ValueError("terrain scope mismatch: %d != %d" %
                             (lengths["triangleScopes"], count))
        limit = SCENERY_MAX_TRIANGLES if kind == "scenery" else MAX_TRIANGLES
        if count > limit:
            raise ValueError("%s source triangle budget exceeded: %d > %d" %
                             (kind, count, limit))
        progress("%s geometry generated: %d triangles" % (kind.capitalize(), n // 11))
        header = meta["meta"]
        if not isinstance(header,dict) or not header or any(k in header for k in fields):
            raise ValueError("scenery capture duplicate field")
        with tmp.open("w", encoding="utf-8") as f:
            f.write(json.dumps(header,separators=(",",":"),allow_nan=False)[:-1])
            for field in fields:
                size = lengths[field]
                f.write("," + json.dumps(field) + ":[")
                for start in range(0,size,STEP):
                    end = min(start+STEP,size)
                    chunk = page.evaluate("([k,a,b])=>globalThis.nativeSceneryCapture[k].slice(a,b)",[field,start,end])
                    if len(chunk) != end-start:
                        raise ValueError("scenery capture short chunk: "+field)
                    if start:
                        f.write(",")
                    f.write(json.dumps(chunk,separators=(",",":"),allow_nan=False)[1:-1])
                    if start % (STEP*20) == 0:
                        progress("%s transfer: %s %d/%d" % (kind.capitalize(),field,end,size))
                f.write("]")
            f.write("}")
        page.evaluate("() => { delete globalThis.nativeSceneryCapture; }")
        check_errors()
        tmp.replace(target)
        return header
    finally:
        if tmp.exists():
            tmp.unlink()
