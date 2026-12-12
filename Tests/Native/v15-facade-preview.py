"""Run from repo root with a baseline .metal path, ModernGL, Pillow and EGL.
Translates selected facade expressions only. Fixed lighting, no specular,
fog, land use, shadows or postprocessing. Not a Metal compiler or device test.
"""

import sys
import moderngl as gl, re
from PIL import Image, ImageChops, ImageStat

ctx = gl.create_standalone_context(backend="egl")


def render(path, mat=1, kind=0, offset=0, tier=0):
    s = open(path).read()

    grade = "0."
    if "out.grade=" in s:
        tag = -2048.0 - offset if offset else 123.0
        grade = s.split("out.grade=")[1].split(";")[0].replace("info.x", f"({tag})")

    def cut(a, b):
        return s[s.index(a) : s.index(b, s.index(a))]

    code = (
        """#version 330
out vec4 frag;
#define saturate(a) clamp(a,0.,1.)
vec3 v9Decode(vec3 c){return pow(c,vec3(2.2));}
vec3 v9EnvRGB(int c){return v9Decode(vec3(c>>16,(c>>8)&255,c&255)/255.);}
#define v9Specular(a,b,c,d,f,g,e) vec3(0.)
#define v9Sky(a,e) mix(vec3(.49,.63,.78),vec3(.15,.33,.68),a)
"""
        + cut("inline float3 v9RGB", "// Native facade")
        + """
void main(){
vec2 wallUV=gl_FragCoord.xy/90.;
float grade=GRADE,worldY=wallUV.y+BASE,wallWidth=14.,wallHeight=21.,tone=.47,wallSeed=23.,seed=3.;
int wallKind=KIND,material=MAT;
vec3 normal=vec3(0,0,1),view=normalize(vec3(7.-wallUV.x,1.65-wallUV.y,9.));
float visibility=1.;
vec3 light=vec3(.92,.85,.77);
vec4 atmosphere=vec4(0.);
"""
        + cut("    bool masonry", "    float3 normal=")
        + cut("    float width=max", "    if(atmosphere.z>.5f)")
        + cut("    float roomSeed", "    return float4(v9Fog(result")
        + """
frag=vec4(pow(max(result,vec3(0)),vec3(1./2.2)),1.);
}"""
    )
    vals = re.findall(r"\{(0x[^}]+)\}", s)[mat].split(",")
    for k, v in zip(
        "stone trim glass bay floorH lit warmth reflectivity seed".split(), vals
    ):
        code = code.replace("s." + k, "(" + v + ")")
    code = (
        code.replace("KIND", str(kind))
        .replace("GRADE", "(" + grade + ")")
        .replace("BASE", str(float(offset + tier)))
        .replace("MAT", str(mat))
        .replace("inline ", "")
        .replace("uint c", "int c")
        .replace("in.", "")
        .replace("e.state.x", "0.65")
        .replace("fmod", "mod")
    )
    code = re.sub("float([234])", r"vec\1", code)
    code = re.sub(r"(\.\d+)f\b", r"\1", code)
    p = ctx.program(
        vertex_shader="#version 330\nvoid main(){gl_Position=vec4(gl_VertexID==1?3:-1,gl_VertexID==2?3:-1,0,1);}",
        fragment_shader=code,
    )
    fb = ctx.simple_framebuffer((1260, 480))
    fb.use()
    ctx.vertex_array(p, []).render(vertices=3)
    img = Image.frombytes("RGB", fb.size, fb.read()).transpose(
        Image.Transpose.FLIP_TOP_BOTTOM
    )

    fb.release()
    p.release()
    return img


new = "Apps/NYC-iOS/NativeV8/NYCV8Massing.metal"
out = Image.new("RGB", (1260, 964))
for i, path in enumerate([sys.argv[1], new]):
    out.paste(render(path), (0, 484 * i))
out.save("NYC.png")
for k in [0, 1, 2]:
    for m in range(6):
        a, b = [render(p, m, k) for p in [sys.argv[1], new]]
        assert (
            a.crop((0, 0, 1260, 110)).tobytes() == b.crop((0, 0, 1260, 110)).tobytes()
        )
        assert (a.tobytes() == b.tobytes()) == (k == 2)
        if k == 1 and m == 0:
            pair = Image.new("RGB", (760, 480))
            for i, img in enumerate([a, b]):
                pair.paste(img.crop((390, 0, 770, 480)), (380 * i, 0))
            pair.save("Entry.png")
print("18 passed")

# Translate the entire group while keeping the same local camera and light.
# A setback starts three floors up, even if its own bottom is at sea level.
for m, height in enumerate([3.7, 3.5, 3.4, 3.9, 3.8, 4.1]):
    for k in (0, 1):
        for tier in (0, 3 * height):
            ref = render(new, m, k, tier=tier)
            for offset in (13.24, -3 * height):
                actual = render(new, m, k, offset, tier)
                delta = ImageStat.Stat(ImageChops.difference(ref, actual)).mean
                assert max(delta) < 0.1, (m, k, tier, offset, delta)
print("48 grade comparisons passed")
if len(sys.argv) > 2:
    for name, offset, tier in [
        ("Grade", 13.24, 0),
        ("Setback", -10.5, 10.5),
        ("Street", 0, 0),
    ]:
        pair = Image.new("RGB", (1260, 964))
        for i, path in enumerate([sys.argv[2], new]):
            pair.paste(render(path, offset=offset, tier=tier), (0, 484 * i))
        pair.save(name + ".png")
