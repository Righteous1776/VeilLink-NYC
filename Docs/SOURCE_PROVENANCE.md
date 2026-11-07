# Source provenance and integrity

The user uploaded `纽约城市.zip` (containing `slop-newyork-main.zip`).
A local audit of that ZIP produced `Scripts/source-manifest.tsv`, covering 69 non-directory files with exact Git blob SHA-1 and byte size.
The original code is Mr.doob's Slop New York (MIT LICENSE). Map data: NYC Open Data and OpenStreetMap contributors (ODbL where applicable).
Every file must be byte-for-byte identical after import; do not take the *latest* upstream branch as equivalent to the supplied snapshot.

`Scripts/import-original.mjs` downloads immutable historical Git blobs using the manifest and re-verifies their hashes. This is a CI/developer operation, never a game runtime dependency.

The later user-edited mobile ZIP contains additional files not present in this manifest. Integrate these separately, preserve originals, and test.
