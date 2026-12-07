# V14 prepack storage evidence — 2026-12-07

Measured input: wall-fixture world artifact 16033320797, run 47757755937, source a1ab52419666b3c5e324bbfa5f48a802c1a073a6. Streamed every ZIP member through the existing generation-2 NYCBLK01 256 KiB raw-DEFLATE codec (level 6), accounting for 24-byte header, 16-byte block table rows, per-block raw fallback, and whole-file raw fallback. Reconstructed and SHA-256-verified logical payloads without modifying the source. Raw JSON indices remain untouched.

| Scope | Raw logical bytes | Candidate stored bytes | Saved bytes |
|---|---:|---:|---:|
| World artifact, 60 files / 19 packed | 459985266 | 156513886 | 303471380 |
| Third-party offline packs, 396 files | 209533440 | 112964725 | 96568715 |
| Combined resource inventory | 669518706 | 269478611 | 400040095 |

Third-party compression evidence: run 47757083358; repeat 47757267076. All 93 decoded GPU payload hashes and all non-GPU files verified. World measurement is a candidate representation of actual artifact contents, not an installed IPA or a new improvement over a previously generation-2-packed release. The two sources have independent provenance and do not establish same-commit installation, physical footprint, visual quality or launch time.

Remaining storage gate: run same-commit installed candidate verification, compact GPU native upload, five-room source draws, cold-start/resume and physical-device performance. Preserve raw mapped indices; do not revive Gen3 without isolated runtime qualification. Do not build IPA during PREPACK-A/B/C.
