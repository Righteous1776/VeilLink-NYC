# V14 indexed vehicle conversion

Six selected vehicle families, 16 LODs. Indexed little-endian float32 attributes and uint32 indices, per-primitive material, original node hierarchy/transforms, content-addressed embedded textures. Quantized normalized attributes numerically expanded; node matrices remain authoritative. Not a drop-in replacement for existing sedan.bin/ride packs. KTX2 transcoding, Swift reader, material/transparency integration, pivot/rider fit and GPU/device tests remain required. No runtime downloads, main merge, world compile or IPA.
