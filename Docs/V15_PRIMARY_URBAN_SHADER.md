# V15 Batch 01 — primary material shader compatibility

The frozen city diagnostic shader is not a substitute for production visual quality. The primary static vertex shader now shares a single projection/triangle-normal/color function between the existing expanded format and the new compact gathers. The road adapter feeds the original StaticOut including packed-normal fallback, UV validity and per-face material ID to nycV11MaterialFragment; flat indexed layers manually gather primitive corners for the original face-normal calculation, rather than changing to screen derivative normals. The new HDR pipeline adapter shares one encoded material table and binds the existing resident buffers without expanding geometry. Its caller must still supply the existing environmental/shadow/road texture bindings, native owner receipts and exclusion of old overlapping geometry. No default game-world switch or pixel parity claim is made. Main-world terrain boundary alignment, old non-ground structure/fixture reconciliation, shadow caster integration and Apple visual comparison remain explicit gates.

## First-person primary surface review

The NativeRC launch argument `--nyc-v15-primary-surface` selects a bounded walk using NYCV8Renderer. Drag the left half to walk and the right half to turn and pitch. The HUD shows the native ground height in NAVD88 metres and local Z after a completed GPU frame. The fixed nine cells cover X and Z from −64 to 128 metres. The player starts at (5, 50) facing decreasing Z. No city checkpoint or normal scene acceptance receipt is produced by walking here.

The primary surface uses the original HDR, shadow, facade and material pipelines. Geometry and collision share the same verified compact road pages. Verify the foundation, native ground and air memberships, and building dimensions before staging a cell. Both passes use the same pad ranges and exclude the diagnostic building triangles. The 48-byte instances retain the original facade style and use one floor datum across setbacks. A failed preparation drops the private native world. There is no dynamic region replacement or boundary transition.

This is an opt-in subset. The default city is unchanged. Legacy road strips, unresolved massing, unclassified scenery including vertical curb sides and landmarks, street anchors, and region transitions still require reconciliation. The review excludes other city layers and actors. It cannot certify whole-world coverage, Apple GPU output, frame cadence or device memory.

### Reproduce

Use the five original GitHub Actions ZIPs named by artifact ID in a clean staging directory. Producer runs and archive digests are pinned in Tools/CI/stage-v15-primary-surface.py. Use Python 3.11 or newer. The stage command refuses to overwrite a NativeWorld directory.

    python3 Tools/CI/stage-v15-primary-surface.py /path/to/archives Build/NativeWorld
    python3 Tools/WorldCompiler/prepare-app-icon.py
    xcodegen generate --spec project.yml

With an available iOS simulator, use the NYCV10UI scheme in NativeRC and run V15PrimarySurfaceUITests/testPrimaryWalk. This checks the completion-backed spawn height and movement. No IPA is needed.

For the Linux data test, compile PrimaryOwnershipHarness with the source list in v15-primary-ownership-runtime.yml. Run it with the staged directories below. Export is optional and for tests only.

    W=Build/NativeWorld
    NYC_SURFACE_EXPORT=/tmp/v15-joined /tmp/v15-primary-ownership "$W/V15Ownership/ownership.json" "$W" "$W/V15FrozenUrban" "$W/V15FrozenStaging/receipt.json"
    g++ -std=c++20 -O2 -fsanitize=address,undefined Engine/Native/World/NYCNativeCore.cpp Tests/Native/V15FrozenSeamMovement.cpp -o /tmp/v15-seams
    /tmp/v15-seams /tmp/v15-joined

Local Linux results with the pinned inputs covered 81 cells, 5,146,427 road triangles, 3,250,896 contact triangles and 294 unique building components. The 1,050-step walk covered 72.275 m from 22.970 to 21.771 m. On 144 cardinal boundaries, 125 supported the two-way trial and 19 had no sampled clear corridor. Those 19 remain under review. The longest connected set of local seam tests does not establish arbitrary routes through the district.

The same native regression also drives a sedan from (5, 50) toward decreasing Z and back from (5, −22) toward increasing Z. Both runs retain all nine cells' obstacles. Require at least 72 metres in the intended direction, over one metre of net relief, all four wheel contacts and a ready, clear vehicle on every fixed tick. The 2 cm per-tick continuity bound applies only to this input and route. The review controls remain pedestrian-only.

## Automated Apple primary-surface gate

The dedicated V15 primary first-person surface simulator workflow reuses the five exact ZIP archives pinned by the Codex staging script. It checks producer metadata, archive SHA-256 and safe unique bundle paths, then builds the current exact source commit and runs only the primary walk UI test. Captures include the GPU-completed spawn, post-movement and idle screenshots, XCTest results, simulator inventory, build log and producer receipts. The gate does not create an IPA, replace normal world resources or certify physical-device performance. Source-stage fixture failures stop the macOS job. Do not count an uncompleted run as Apple acceptance.

## Final street markings, opt-in native layer

The pinned 48571542683 final-alignment artifact (16417388430, archive SHA-256 53cee083d61ef569e52c3c74eedc9b0a779422c5cdce6a3ae30482308346d0fe) provides 3,236 admitted marks and 99,624 triangles. The native final initializer validates the exact alignment receipt, source revisions, per-cell payloads and per-fragment source ID, RGB and triangle counts. It rejects held fragments, corrupted payloads and unexpected identities. The existing fixed nine-cell surface review can opt in by placing the verified artifact under NativeWorld/V15PrimaryStreet and adding --nyc-v15-primary-street-paint alongside --nyc-v15-primary-surface. The existing HDR static shader draws the layer after the ground, with the original 12 mm clearance, no additional collision or shadow casters. The preview budgets decode/upload before allocation and counts actual retained GPU buffer charges. Ordinary preview and default game remain unchanged. Apple rendering for this new option is not yet verified; the dedicated Linux gate exercises the actual 81-cell source artifact. Furniture and trees remain separate unresolved runtime integration work.
