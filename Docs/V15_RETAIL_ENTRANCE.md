# Game-assigned physical market entry
Existing original massing float4 records include explicit shop facade bits. Decode them with the same yaw and whole-bay spacing used in the native facade shader. A bounded resident-cell index admits nearby stopped walkers only, requires a matching exterior ground height and native collision-checked current return anchor, and requires matching completed GPU scene evidence before the HUD offers the entrance. The assigned market is fictional and no claim is made about real NYC commercial addresses or actual reconstructed doors. Direct market state uses the original mall source assets and separate exit semantics, with backward-compatible optional checkpoint field. No teleport into a building or new scene engine. Source/physics revisions evict stale candidates; no global world mutation. No IPA.

## Street-level facade detail

The native non-legacy massing shader marks the tone-selected market bay with paired doors, a brass plaque and a striped valance. Other display bays use filtered shelf and package silhouettes. Residential entries have recessed panels and a divided light. These are surface details on existing geometry. The plaque identifies a candidate, with actual entry still controlled by the ground, collision and publication checks. No additional buffers, textures or draws. Fragment cost remains unmeasured.

For a fixed-light comparison with Pillow, ModernGL and EGL installed, run from the repository root.

    git show c9c0dde:Apps/NYC-iOS/NativeV8/NYCV8Massing.metal > /tmp/base.metal
    python Tests/Native/v15-facade-preview.py /tmp/base.metal

NYC.png shows baseline above candidate. Entry.png shows baseline on the left. The GLSL diagnostic checks six styles across shops, residential entries and rear walls. It omits native lighting and cannot validate Metal compilation, device quality or performance.

## Graded facade diagnostics

The current city keeps its existing geometry. The optional --nyc-v15-facade-grades argument reads Massing/massing.json and Massing/components.json under the offline world directory. Use with matching translated records. It does not install the district, move buildings or change collision. An original, unshifted pack will not show the grade correction.

On near and skyline buffer rebuilds, compare the exact translated record digest after ID deduplication. Only matching upload copies encode -2048 minus offsetY in the unused GPU ID field. CPU IDs stay intact. Unsigned IDs and unmatched records use zero grade. World-space lighting and shadows retain true elevation. The facade uses the group datum for floors, partial tiers, cornices and masonry. Candidate hash cost and native Metal compilation still need device/build validation.

For the original comparison plus a second baseline showing the grade change, run

    git show 7fca9d5:Apps/NYC-iOS/NativeV8/NYCV8Massing.metal > /tmp/street.metal
    python Tests/Native/v15-facade-preview.py /tmp/base.metal /tmp/street.metal

Street.png compares flat shops. Grade.png uses +13.24 m. Setback.png places a third-storey setback base at world zero with a -10.5 m group offset. All show baseline above candidate. The diagnostic exercises the shader tag expression on synthetic data, not Swift loading or live gameplay.
