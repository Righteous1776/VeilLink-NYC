# Verified status

- Repository bootstrap has a README; this development commit creates iOS, offline build and source recovery scaffolding.
- The user's original ZIP has **69 files** with content hashes recorded in Scripts/source-manifest.tsv.
- Import workflow fetches the immutable original Git blobs from upstream history into Engine/Scene; it verifies exact byte length and Git SHA-1 before writing.
- CI results are not known until GitHub Actions reports them.
- This branch is **not** a signed IPA, not an implemented Bluetooth transport, not a multiplayer game, and has not passed iPhone GPU testing.
- The uploaded ZIP's later MOBILE/VEILLINK modifications are not yet merged into these original 69 files. See Docs/NEXT.md.
