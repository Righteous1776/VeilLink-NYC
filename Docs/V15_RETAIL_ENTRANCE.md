# Game-assigned physical market entry
Existing original massing float4 records include explicit shop facade bits. Decode them with the same yaw and whole-bay spacing used in the native facade shader. A bounded resident-cell index admits nearby stopped walkers only, requires a matching exterior ground height and native collision-checked current return anchor, and requires matching completed GPU scene evidence before the HUD offers the entrance. The assigned market is fictional and no claim is made about real NYC commercial addresses or actual reconstructed doors. Direct market state uses the original mall source assets and separate exit semantics, with backward-compatible optional checkpoint field. No teleport into a building or new scene engine. Source/physics revisions evict stale candidates; no global world mutation. No IPA.

## Street-level facade detail

The native non-legacy massing shader marks the tone-selected market bay with paired doors, a brass plaque and a striped valance. Other display bays use filtered shelf and package silhouettes. Residential entries have recessed panels and a divided light. These are surface details on existing geometry. The plaque identifies a candidate, with actual entry still controlled by the ground, collision and publication checks. No additional buffers, textures or draws. Fragment cost remains unmeasured.

For a fixed-light comparison with Pillow, ModernGL and EGL installed, run from the repository root.

    git show c9c0dde:Apps/NYC-iOS/NativeV8/NYCV8Massing.metal > /tmp/base.metal
    python Tests/Native/v15-facade-preview.py /tmp/base.metal

NYC.png shows baseline above candidate. Entry.png shows baseline on the left. The GLSL diagnostic checks six styles across shops, residential entries and rear walls. It omits native lighting and cannot validate Metal compilation, device quality or performance.

The current renderer uses world floor zero. Translated V15 massing needs the shared building elevation offset before selecting the street floor. Local box bottoms alone would add false entrances to upper setback tiers. Validate this independently before enabling translated massing.
