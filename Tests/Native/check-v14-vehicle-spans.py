"""Lightweight cross-language geometry span contract, not GPU or asset compilation."""
from pathlib import Path
root = Path(__file__).resolve().parents[2]
def read(p):
    return (root / p).read_text()
base = "Apps/NYC-iOS/NativeV8/"
metal = read(base + "NYCV8Actors.metal")
swift = read(base + "NYCV8Actors.swift")
person = read(base + "NYCV10Person.swift")
capture = read("Tools/WorldCompiler/capture-actors.mjs")
compile = read("Tools/WorldCompiler/compile-actors.mjs")
verify = read("Tools/WorldCompiler/verify-native-packs.mjs")
assert "vid<2580u+36u*47u" in metal
assert "glass[ix[vid-(2580u+36u*47u)]]" in metal
assert "vertexStart:2580+47*36,vertexCount:6" in swift
assert "16*36+32*8*6+13*36+47*36" in swift
assert 16*36+32*8*6+13*36 == 2580
assert "extraCenters[12]" in metal and "extraSizes[12]" in metal
assert "vertexCount:24*36" in person and "return 24*12" in person
for a,b,n in [("motorDetailVertices","motor.detailVertices",26),("heliDetailVertices","hi.detailVertices",28)]:
    assert f"{a}!=={n}*36" in capture
    assert f"{a}!=={n*36}" in compile
    assert f"{b}!=={n*36}" in verify
print("V14 cockpit/glazing and exterior geometry span contracts PASS")
