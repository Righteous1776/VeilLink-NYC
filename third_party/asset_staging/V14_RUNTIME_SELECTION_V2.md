# V14 second-pass selection

Source snapshot caddb8faedb223617fbe9d9796031e7389fb89ab; no new downloads, world build, main merge or IPA.

- P0: family-sedan, city-bicycle, sport-motorcycle, light-helicopter, yellow-taxi, city-bus, traffic-signal-mast, Asphalt021, road-patched, sidewalk, vehicle-door-sfx, rain-ambience
- P1: fire-hydrant, bollard, street_lamp_01, modular_fire_escape, utility_box_02, glass-facade, red-brick, Concrete012, nyc-street-signs, interface-sounds
- P2: glass-bus-shelter, street_lamp_02, manhole-cover, concrete_road_barrier_02, subway-entrance, storm-drain, metal_trash_can, generic-billboard, jazz-bed, surface-footsteps, universal-animation, night-driving-music, quiet-interior-music, daytime-driving-music

New audio: vehicle-door-sfx (A) — Audition, normalize, convert offline; trigger only after committed vehicle transition.; rain-ambience (A) — Audition loop seam; offline resample; weather gain and cabin attenuation; do not double rain.; night-driving-music (B) — Audition; stream bundled AAC; respect independent volume and off default.; quiet-interior-music (B) — Audition, offline transcode, test transition.; daytime-driving-music (B) — Audition both day tracks; retain Eat as alternate; stream AAC; no automatic playback..

Deferred: wet-street-passbys — CC-BY-SA-4.0 attribution/share-alike review pending, recording location unverified.; generic-subway-sfx — No matching functioning subway travel state; generic synthetic assets, not MTA recordings.; city-park-and-NYC-rail-field-audio — CC-BY-SA-4.0 review pending; actual NYC rail recording retained but not runtime approved.; daytime-alternate-eat — Reserve for comparison audition; smaller Make Funk is initial conditional candidate..

Vehicle conversion: 16 verified LOD files, 488187 triangles across LODs, 17387208 indexed geometry bytes, 13509268 bytes in 37 unique KTX2 textures. Actual native texture conversion and device testing remain open. No audio audition or visual validation claimed.
