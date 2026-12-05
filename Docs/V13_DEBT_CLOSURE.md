# V13 debt closure — strict batch gate
Do not start batch 05 until batch 01–04 functional debt is closed or a specific external blocker is recorded. Separate SOURCE, automated tests and physical device evidence. No IPA release claim.
## 01B fleet
Original SUV and lofted MTA-style bus geometry (body, pods, mirror, wheel and sign panel) captured offline, checksummed, loaded and instanced. Native type from stable ID, radius/following/acceleration/speed/connector and crossing clearance differentiated. Conservative circular envelope, not articulated vehicle dynamics. Bus paint/window/lamp masks approximated in Metal; original destination-sign texture, animated wheels, exact bus line and stop timetable still open. Runtime uses actual meshes, not sedan scaling. Fleet pack is optional in loader but required in new production bundle. New type-derived checkpoint semantics require matching build. Native fleet test and package byte comparisons added; CI pending.
## Remaining
01 global OD routing: implemented directed bounded A* (4096 expansions, 512 lanes, congestion cost), at most one NPC plan attempt per actor tick. Valid path owns next hop; disconnected/capped targets retry after 100 ticks. Route cache is ephemeral and regenerated after restore, not exact persisted OD continuation. Need real-map route reachability and A15 latency profiling. Source bus sign/material parity and bus stops/schedules still open.
02 full destinations/daily schedule, district/time population, crossing signal phase and real DOT timing data (external).
03 cockpit, suspension/tires, non-sedan persistence, advanced haptics.
04 occupancy lighting, volumetric cloud, shelter and physical weather. Physical device QA remains distinct.

Cross-system correction: player-world dynamic circle admission accepts finite radii up to 8 m (old limit 5 rejected the 6.1 m bus envelope); tested valid bus and invalid oversize. Terminal retirement threshold follows vehicle radius. Allocation failure in route planning falls back rather than escaping the C ABI.

## 01D trip continuation and synthetic service stops
- Bus stops at 55% of selected long lanes, one stop per lane traversal, with eight-second fixed dwell and following traffic constrained by existing gap logic. This is fictional simulation, not official MTA service or a fixed M1 route.
- Versioned bounded trip checkpoint persists route owner, actor IDs, goal, retry, route cursor, full directed route, last stop and dwell. Old checkpoints remain readable (without trip continuation). Native restore checks slots, actor identity, lane IDs, adjacency, route cursor, goal and dwell before replacing trip state. Swift rejects invalid extensions and clears partially restored traffic.
- Added stop/dwell continuation test, invalid version rejection, and isolated prior bus envelope test. Exact source sign texture and wheel animation remain open, as do verified MTA stop/route inventory and real-device evidence.
