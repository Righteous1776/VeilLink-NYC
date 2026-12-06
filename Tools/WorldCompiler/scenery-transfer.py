"""Bounded browser-to-file transfer for scenery capture. No geometry changes."""
import json

FIELDS = ("triangles", "triangleMaterialIDs", "vertexAttributes")
STEP = 110_000
MAX_TRIANGLES = 1_000_000

def transfer(page, target, *, progress=print, check_errors=lambda: None):
    tmp = target.with_suffix(target.suffix + ".tmp")
    try:
        meta = page.evaluate("""() => {
            globalThis.nativeSceneryCapture = globalThis.nycCaptureScenery();
            const {triangles,triangleMaterialIDs,vertexAttributes,...meta}=globalThis.nativeSceneryCapture;
            return {meta,lengths:{triangles:triangles.length,triangleMaterialIDs:triangleMaterialIDs.length,vertexAttributes:vertexAttributes.length}};
        }""")
        check_errors()
        lengths = meta["lengths"]
        n = lengths["triangles"]
        if (type(n) is not int or n <= 0 or n % 11 or n // 11 > MAX_TRIANGLES
                or lengths["triangleMaterialIDs"] != n // 11
                or lengths["vertexAttributes"] != n // 11 * 18):
            raise ValueError("scenery capture array lengths")
        progress("Scenery geometry generated: %d triangles" % (n // 11))
        header = meta["meta"]
        if not isinstance(header,dict) or not header or any(k in header for k in FIELDS):
            raise ValueError("scenery capture duplicate field")
        with tmp.open("w", encoding="utf-8") as f:
            f.write(json.dumps(header,separators=(",",":"),allow_nan=False)[:-1])
            for field in FIELDS:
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
                        progress("Scenery transfer: %s %d/%d" % (field,end,size))
                f.write("]")
            f.write("}")
        page.evaluate("() => { delete globalThis.nativeSceneryCapture; }")
        check_errors()
        tmp.replace(target)
        return header
    finally:
        if tmp.exists():
            tmp.unlink()
