# Third-party urban asset intake — V14

Staging only. No runtime or world build changes. No paid assets authorized. Sources must be downloaded at build/preparation time, never at runtime. License and provenance must be checked against the actual archive; do not copy paid-only content or mixed-license packs indiscriminately.

| Priority | Source | Candidate | License advertised | Intended use |
|---|---|---|---|---|
| P0 | https://quaternius.com/packs/downtowncitymegakit.html | Downtown City MegaKit (315 models total, 60–70% free per publisher) | CC0 | NYC/Boston facades, windows, cornices, storefronts, sidewalks, props; prioritize free standard edition |
| P0 | https://ambientcg.com/view?id=Road015C | Road015C | CC0 | Road asphalt material |
| P0 | https://ambientcg.com/view?id=Facade001 | Facade001 | CC0 | Reflective facade |
| P0 | https://polyhaven.com/a/asphalt_floor | Asphalt Floor | CC0 | Road surface variants |
| P0 | https://polyhaven.com/a/concrete_pavement_02 | Concrete Pavement 02 | CC0 | Sidewalks only |
| P0 | https://polyhaven.com/a/concrete_tile_facade | Concrete Tile Facade | CC0 | Building exteriors |
| P1 | https://polyhaven.com/a/fire_hydrant | Fire Hydrant | CC0 | Street prop |
| P1 | https://kenney.nl/assets/city-kit-roads | City Kit Roads | CC0 | Small road props, distant road modules |
| P1 | https://kenney.nl/assets/car-kit | Car Kit | CC0 | Distant traffic only pending style review |
| P1 | https://quaternius.com/packs/cars.html | Cars Pack | CC0 | Traffic variation; inspect interior separately |
| P1 | https://quaternius.com/packs/animatedmen.html | Animated Men | CC0 | NPC animation/LOD evaluation |
| P1 | https://3dmodelscc0.itch.io/city-environment-pack | City Environment Pack | CC0 | Street furniture and utility props |
| P2 | https://data.nyc.gov/City-Government/NYC-3D-Model-by-Community-District/u5j4-zxpn | NYC building geometry (2014) | Terms not yet verified | Compare against existing geometry only; no bulk import |

## Admission gates
- Record source URL, author, exact revision/archive, license evidence, checksum, original and packed bytes; quarantine unknown provenance.
- Use per-category geometry/texture budgets; visual style review against existing NYC assets. Near-camera assets require better detail than distant low-poly placeholders. Vehicle cockpit assets require roof/interior visibility, wheel transforms and collision separation.
- Keep original and packed paths separate; deduplicate by content hash; generate LODs and texture atlases; evaluate GPU-native compression supported by the actual iOS renderer before converting.
- No map/road topology replacement without compatibility checks. Distinguish asphalt, sidewalk, plaza and crosswalk materials.
- Report installed size delta, startup time, peak RAM, frame-time percentiles and visual screenshots on target iPhone 13 Pro. Preserve current world artifact fingerprint unless world inputs truly changed.
- No main merge, IPA build or automatic runtime integration as part of intake.
