# V14 native compressed textures

Adds independent validation of the offline ASTC/ETC2 block ABI, trusted manifest SHA-256 and per-texture SHA-256, bounded mip ranges and explicit material color-space selection. Apple upload entry point is optional, not yet called from production rendering. Linux layout fixtures do not exercise Metal. Candidate bytes remain on staging; actual SDK typecheck, GPU upload and visual tests, resource admission and material/node bindings remain open. No world rebuild or IPA.
