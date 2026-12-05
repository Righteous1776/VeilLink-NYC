# V13 batch 01 — Traffic 2.0 / increment A

Status: SOURCE IMPLEMENTATION / CI AND PHYSICAL ACCEPTANCE NOT CLAIMED.

- Native traffic stops 2.5 m before synthetic red/amber-controlled approaches; no reverse motion when a phase changes after the stop line. Existing connector reservation remains authoritative.
- Player/parked sedan circles copied by the simulation owner before each actor tick. Lane advancement is clipped to footprint entry, connector acquisition checks sampled swept segments, and reserved connectors can stop without relinquishing ownership. Existing overlap permits outward escape only. This is conservative game collision, not an oriented vehicle dynamics model; high-speed player movement between actor ticks remains a limitation.
- Per-tick lane occupancy and bounded two-lane lookahead (up to 16 downstream links), deterministic ties. Not global origin/destination routing.
- Native signal snapshots copy up to 96 nearby synthetic approaches, nearest-first, with the exact current phase from the traffic owner. Metal draws procedural roadside poles and emissive red/amber/green lens boxes in resident cells; diagnostic comparison suppresses them. Positions are inferred lane-side offsets, not NYC DOT inventory or surveyed sidewalk placement. No imported assets modified.
- Existing 48-car ceiling, 10 Hz actor stepping, checkpoint fields, candidate selection, app version and signing remain unchanged. No new bus model or bus timetable in this increment.
- Tests added to the existing native TrafficTests for bounded signal copy, phase agreement, red stop line, atomic obstacle validation, stop and resume. CI must establish compile/test success at the new SHA; real device checks required for visuals, placement, collisions and frame pacing.
- Remaining batch work: licensed/captured bus and varied vehicle geometry plus differentiated dimensions; global OD routing and bounded replan; crossing coordination with pedestrians (batch 02); real A15 profiling and exact asset parity. No IPA claim.
