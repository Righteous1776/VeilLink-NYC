# V14 Batch 01 closure checklist

This is an implementation and evidence ledger, not release certification.

- Storage: generation 1 passed automated RC; generation 2 measured 163,274,582 app logical bytes, resume regression under investigation. Generation 3 measured 137,130,043 bytes but was withdrawn for runtime regression. Current generation 2 stability revision retains raw mapped indices.
- Collision: sedan-to-NPC OBB regression passed; full sedan body against static obstacles now implemented; current commit needs regression and device proof.
- Vehicles: remote recall, steering/lean, helicopter lateral controls, sedan roof liner, bike/motorcycle mesh in first person and procedural helicopter cabin. All require same-commit device acceptance.
- City: targeted repair for curb polygons 1252/1264/1265/1274 along 7th Avenue at the 18.3 m road width. The prior audit located 12 non-road center probes across lanes 1535/1536/1539/1540. The new generated world must pass the targeted center-line gate. Real Broadway pedestrian plazas remain intact.
- Transit: existing 15 simulated stop entities and shared map projection are implemented. Authentic MTA stop inventory is NOT imported; official source https://data.ny.gov/Transportation/MTA-Bus-Stops/2ucp-7wg5/about_data . Exact georeferencing, data provenance and offline import must be verified before claiming real stops.
- Trees: existing lane corridor exclusion implemented; full outskirts visual verification remains.
- Additional UI: weather menu flattened, transient notices dismissible.
- Release: unsigned IPA, automated source-matched CI and physical A15 QA are separate gates. Do not mark Batch 01 complete until required same-commit runtime/road/physical evidence is present. Keep Bundle ID and save compatibility. City source correction necessarily changes the asset fingerprint once; subsequent runtime-only changes must reuse the new verified raw asset.
