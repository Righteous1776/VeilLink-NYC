#ifndef NYC_NATIVE_CORE_H
#define NYC_NATIVE_CORE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct NYCWorld NYCWorld;
enum { NYC_TILE_CAPACITY = 64, NYC_TILE_ACTIVE = 1, NYC_TILE_RESIDENT = 2, NYC_TILE_PREFETCH = 3, NYC_TILE_CACHED = 4 };
typedef struct { int32_t x, z; uint32_t state, reserved; } NYCTile;
typedef struct {
    double x, z, vx, vz;
    uint64_t tick, loaded, evicted;
    uint32_t count, pending, active, reserved;
} NYCWorldStats;
// Single-owner API. Serialize calls; no pointers into internal storage escape.
NYCWorld *nyc_world_create(void);
void nyc_world_destroy(NYCWorld *world);
// Restore observer only; reset motion, physical cells and streaming schedule.
int nyc_world_restore_observer(NYCWorld *world,double x,double z);
void nyc_world_step(NYCWorld *world, double inputX, double inputZ, double seconds);
// Native driving fixture; collision data copied into world-owned spatial cells.
typedef struct { float x,z,halfX,halfZ,yaw; } NYCObstacle;
typedef struct { float ax,ay,az,bx,by,bz,cx,cy,cz; } NYCGroundTriangle;
typedef struct { double heading,speed,groundY; uint32_t blocked,ready; } NYCDriveStats;
enum { NYC_DRIVE_CLEAR=0, NYC_DRIVE_WAITING=1, NYC_DRIVE_COLLISION=2, NYC_DRIVE_NO_GROUND=3 };
int nyc_world_set_physics_cell(NYCWorld *world,int32_t x,int32_t z,
    const NYCObstacle *obstacles,uint32_t obstacleCount,const NYCGroundTriangle *ground,uint32_t groundCount);
// Explicit surveyed ground domain. Caller must supply matched render geometry and
// aligned obstacle layers; no inferred bridge/tunnel surfaces or flat fallback.
// Triangles are upward-wound, within their 64 m cell, in world metres.
int nyc_world_set_surveyed_physics_cell(NYCWorld *world,int32_t x,int32_t z,
    const NYCObstacle *obstacles,uint32_t obstacleCount,const NYCGroundTriangle *ground,uint32_t groundCount);
void nyc_world_remove_physics_cell(NYCWorld *world,int32_t x,int32_t z);
// Move a complete set of surveyed cells from an isolated staging world.
// Interleaved x,z coordinates; 1..9 distinct cells. No partial transfer
// on preflight rejection. Both worlds must be exclusively owned by caller.
int nyc_world_transfer_surveyed_cells(NYCWorld *destination,NYCWorld *staging,
                                      const int32_t *coordinates,uint32_t count);
// Atomic surveyed residency delta. Each coordinate list has 0..9 unique
// cells; overlap is explicit replacement. Refuses missing, incomplete or
// legacy retirement and implicit overwrite. On rejection neither world
// changes. Caller must exclusively own both worlds and separately qualify
// visual/contact identity, protected/occupied cells and lifecycle scope.
int nyc_world_transition_surveyed_cells(NYCWorld *destination,NYCWorld *staging,
    const int32_t *incoming,uint32_t incomingCount,const int32_t *retiring,uint32_t retiringCount);
// Single-owner read-only capacity receipt, excludes allocator overhead and
// world-global state. Includes actual vector capacities, not element counts.
typedef struct {
    uint64_t groundBytes,binBytes,obstacleBytes,airBytes,cellBytes;
    uint32_t groundCount,binMemberships,present;
} NYCPhysicsMemoryReceipt;
NYCPhysicsMemoryReceipt nyc_world_physics_memory(const NYCWorld *world,int32_t x,int32_t z);
// Bounded copied dynamic footprints; separate from static streamed collision.
typedef struct { float x,z,radius; } NYCDynamicCircle;
// The traffic population limit is unchanged. Six additional oriented
// footprints are reserved for the player's existing parked road fleet.
enum { NYC_DYNAMIC_CAPACITY=192, NYC_DYNAMIC_VEHICLE_CAPACITY=54 };
int nyc_world_set_dynamic(NYCWorld *world,const NYCDynamicCircle *circles,uint32_t count);
// Optional exact oriented traffic and parked-car footprints for the leading circle entries.
// The circle snapshot remains the conservative fallback for non-sedan modes.
int nyc_world_set_dynamic_vehicles(NYCWorld *world,const NYCObstacle *vehicles,uint32_t count);
// Check a short ground transfer without resetting resident cells; apply only
// after mobility generation acknowledgement. Static geometry only.
uint32_t nyc_world_local_transfer(NYCWorld *world,double x,double z,double endRadius,uint32_t apply);
// Parking transfer: aircraft 0 ground, 1 aircraft entry, 2 aircraft exit.
uint32_t nyc_world_park_transfer(NYCWorld *world,double x,double z,double endRadius,uint32_t aircraft,uint32_t apply);
// Experimental surface-controller family selection. Default sedan is unchanged.
// Selection is a stopped, fully resident, unobstructed native transaction.
// Existing player checkpoint format does not persist this optional family ID.
enum {
    NYC_FLEET_SEDAN=0, NYC_FLEET_GT=1, NYC_FLEET_MUSCLE=2,
    NYC_FLEET_SUPERCAR=3, NYC_FLEET_FORMULA=4, NYC_FLEET_PICKUP=5
};
typedef struct {
    uint32_t id;
    double halfX,halfZ,halfTrack,halfWheelbase,wheelRadius,mass,centerOfMass;
    double forwardLimit,reverseLimit,acceleration,braking,steeringLimit;
} NYCRoadDriveProfile;
uint32_t nyc_road_drive_profile(uint32_t family,NYCRoadDriveProfile *out);
uint32_t nyc_world_drive_family(const NYCWorld *world);
uint32_t nyc_world_select_drive_family(NYCWorld *world,uint32_t family,uint32_t apply);
// Simulation-owner entry transaction. Probe may target a nearby parked
// location, commit only after the existing transfer moved to that location.
uint32_t nyc_world_enter_drive_family(NYCWorld *world,uint32_t family,double x,double z,double heading,uint32_t apply);
uint32_t nyc_world_leave_drive_family(NYCWorld *world);
void nyc_world_reset_drive(NYCWorld *world,double heading);
void nyc_world_drive_step(NYCWorld *world,double steer,double throttle,double seconds);
// Separate analog gas/brake and explicit gear; legacy API retained.
void nyc_world_drive_controls(NYCWorld *world,double steer,double gas,double brake,uint32_t reverse,double seconds);
NYCDriveStats nyc_world_drive_stats(const NYCWorld *world);
// Reduced-order sedan dynamics. Positive pitch raises the nose; positive roll raises +X.
typedef struct {double pitch,roll,heave,steering,wheel,grip,slip;uint32_t contacts;} NYCDriveDynamics;
void nyc_world_drive_surface(NYCWorld *world,double steer,double gas,double brake,uint32_t reverse,double wetness,double seconds);
NYCDriveDynamics nyc_world_drive_dynamics(const NYCWorld *world);
// Per-wheel normalized loads and accelerations (force / vehicle mass).
// Indices: front model -X,+X; rear model -X,+X.
typedef struct {double load,longitudinal,lateral,utilization;} NYCDriveWheelForce;
NYCDriveWheelForce nyc_world_drive_wheel_force(const NYCWorld *world,uint32_t index);
// Optional sedan checkpoint extension. Ground contacts are re-probed after restore.
typedef struct {double pitch,roll,heave,steering,wheel,pitchVelocity,rollVelocity,heaveVelocity;} NYCDriveContinuation;
NYCDriveContinuation nyc_world_capture_drive_continuation(const NYCWorld *world);
int nyc_world_restore_drive_continuation(NYCWorld *world,const NYCDriveContinuation *state,uint32_t apply);
// Read-only query: same collision and residency checks used by drive_step.
NYCDriveStats nyc_world_probe_drive(const NYCWorld *world,double x,double z);
// Presentation-only, single-owner read. No obstacle or vehicle footprint query.
// Legacy cells return the legacy actor baseline; surveyed cells return their
// installed contact height. Missing/uncovered cells have no valid height.
enum { NYC_ACTOR_GROUND_UNKNOWN=0, NYC_ACTOR_GROUND_LEGACY=1, NYC_ACTOR_GROUND_SURVEYED=2 };
uint32_t nyc_world_has_surveyed_ground(const NYCWorld *world);
uint32_t nyc_world_actor_ground(const NYCWorld *world,double x,double z,double *height);
// Shared game-road contact receipt, independent of vehicle ownership.
// All five probes must be from the same surveyed domain for a graded fit.
// The output is untouched for missing/invalid input.
enum {
    NYC_ROAD_SURFACE_UNKNOWN=0, NYC_ROAD_SURFACE_LEGACY=1,
    NYC_ROAD_SURFACE_SURVEYED=2, NYC_ROAD_SURFACE_REVIEW=3
};
enum { NYC_ROAD_SEDAN=0, NYC_ROAD_BICYCLE=1, NYC_ROAD_MOTORCYCLE=2, NYC_ROAD_BUS=3 };
typedef struct {
    double centerY,supportY,forwardGrade,crossGrade,residual;
    double normalFactor;
    uint32_t mode,contacts;
} NYCRoadSurface;
uint32_t nyc_world_road_surface(const NYCWorld *world,double x,double z,double heading,uint32_t vehicle,NYCRoadSurface *out);
// Shared bus support frame: world coordinates in metres, model +Z forward.
// A surveyed frame is admitted from four contacts and center; legacy and
// supported-but-nonplanar surfaces use an explicitly classified level frame.
enum {
    NYC_BUS_FRAME_UNKNOWN=0, NYC_BUS_FRAME_LEGACY=1,
    NYC_BUS_FRAME_SURVEYED=2, NYC_BUS_FRAME_LEVEL=3
};
typedef struct {
    double x,y,z,heading,pitch,roll,residual;
    uint32_t mode;
} NYCBusFrame;
typedef struct {double x,y,z;} NYCBusPoint;
uint32_t nyc_world_bus_frame(const NYCWorld *world,double x,double z,double heading,NYCBusFrame *out);
uint32_t nyc_bus_frame_point(const NYCBusFrame *frame,double localX,double localY,double localZ,NYCBusPoint *out);
// Check current observer position, including helicopter rotor clearance.
uint32_t nyc_world_probe_spawn(const NYCWorld *world,uint32_t helicopter,double radius);
typedef struct { double heading,speed,groundY,distance; uint32_t blocked,ready; } NYCWalkStats;
void nyc_world_reset_walk(NYCWorld *world,double heading);
void nyc_world_walk_step(NYCWorld *world,double x,double z,double seconds);
NYCWalkStats nyc_world_walk_stats(const NYCWorld *world);
// Read-only static terrain/footprint probe; identical radius to walking.
// Does not grant dynamic-obstacle clearance or modify observer motion.
NYCWalkStats nyc_world_probe_walk(const NYCWorld *world,double x,double z);
typedef struct {double heading,speed,groundY,lean,wheel,crank;uint32_t blocked,ready;} NYCRideStats;
void nyc_world_reset_ride(NYCWorld *world,double heading);
void nyc_world_ride_step(NYCWorld *world,double steer,double throttle,uint32_t motor,double seconds);
NYCRideStats nyc_world_ride_stats(const NYCWorld *world);
typedef struct {float x,z,halfX,halfZ,yaw,minY,maxY;} NYCAirObstacle;
typedef struct {double heading,speed,altitude,verticalSpeed,pitch,roll,rotor;uint32_t blocked,ready;} NYCFlightStats;
int nyc_world_set_air_cell(NYCWorld *world,int32_t x,int32_t z,const NYCAirObstacle *obstacles,uint32_t count);
// Atomic complete cell install: all three arrays are validated and staged
// before replacing the previous cell. surveyed must be 0 or 1.
int nyc_world_set_complete_physics_cell(NYCWorld *world,int32_t x,int32_t z,
    const NYCObstacle *obstacles,uint32_t obstacleCount,const NYCGroundTriangle *ground,uint32_t groundCount,
    const NYCAirObstacle *air,uint32_t airCount,uint32_t surveyed);
// Exact ordered surveyed terrain/road/pad partition. No inferred support
// or automatic precedence. Existing highest-surface APIs remain unchanged.
enum {NYC_SUPPORT_TERRAIN=1,NYC_SUPPORT_ROAD=2,NYC_SUPPORT_PAD=4};
typedef struct {double terrain,road,pad;uint32_t mask;} NYCSupportLayers;
typedef struct {double height;uint32_t layer,ordinal;} NYCSupportChoice;
int nyc_world_set_layered_physics_cell(NYCWorld *world,int32_t x,int32_t z,
    const NYCObstacle *obstacles,uint32_t obstacleCount,const NYCGroundTriangle *ground,uint32_t groundCount,
    uint32_t terrainCount,uint32_t roadCount,uint32_t padCount,const NYCAirObstacle *air,uint32_t airCount);
// Returns 1 for a resident layered cell, even when no triangle covers the
// point; mask then equals zero. Output untouched for missing/legacy input.
uint32_t nyc_world_support_layers(const NYCWorld *world,double x,double z,NYCSupportLayers *out);
// Read-only bounded continuity selection. No actor lease, obstacle clearance,
// movement or gameplay activation implied. Output untouched on failure.
uint32_t nyc_world_resolve_support(const NYCWorld *world,double x,double z,double reference,
    double maxRise,double maxDrop,uint32_t allowed,uint32_t preferred,NYCSupportChoice *out);
// Explicit opt-in layered walking using the original fixed-step integrator.
// Seed support from the current-position resolver; subsequent calls use
// its returned receipt. No implicit fallback to a higher layer. Returns
// zero on invalid/stale receipt without advancing the world. A successful
// call may still be blocked by ordinary collision or unavailable support.
uint32_t nyc_world_walk_step_layered(NYCWorld *world,double x,double z,double seconds,
    uint32_t allowed,NYCSupportChoice *support);
// Independent elevated roadway candidates, owned by the same streamed
// physics cell. No legacy ground/drive/actor query can see this layer.
// ID and generation must come from an independently verified producer;
// this API does not itself grant world or gameplay admission.
enum { NYC_BRIDGE_BROOKLYN=1,NYC_BRIDGE_VERRAZZANO=2,NYC_BRIDGE_CONTACT_CAPACITY=2048 };
// X/Z remain the exact float32 coordinates local to the 64m visual cell;
// Y is world elevation. Avoid quantizing their sum at far-world coordinates.
typedef struct { NYCGroundTriangle surface; uint32_t bridge,segment; } NYCBridgeContactTriangle;
typedef struct {
    double x,z,height;
    uint64_t generation;
    uint32_t bridge,segment,ordinal;
} NYCBridgeSupportReceipt;
// Atomically attach a bounded, upward, clipped candidate to an existing
// complete cell. Ordinary cell replacement/retirement invalidates it.
// A failed install leaves all previous authority unchanged.
int nyc_world_set_bridge_contact_cell(NYCWorld *world,int32_t x,int32_t z,
    const NYCBridgeContactTriangle *triangles,uint32_t count,uint64_t generation);
// Explicit seed requires identity, generation and near-exact reference
// height. Never select the highest surface or switch to a different bridge.
// Result remains unchanged on failure, and these queries do not move actors.
uint32_t nyc_world_seed_bridge_support(const NYCWorld *world,double x,double z,double reference,
    uint32_t bridge,uint64_t generation,NYCBridgeSupportReceipt *out);
// Revalidate the old receipt, sample the bounded path (<=0.5m), require
// adjacent segment continuity and same generation. No obstacle/lane/actor
// clearance is implied; callers must not use it as gameplay authority.
uint32_t nyc_world_follow_bridge_support(const NYCWorld *world,const NYCBridgeSupportReceipt *prior,
    double x,double z,NYCBridgeSupportReceipt *out);
// Read-only shelter: 0 exposed, 1 overhead solid mass, 2 unknown residency/invalid.
uint32_t nyc_world_roof_cover(const NYCWorld *world,double x,double z,double eyeY);
void nyc_world_reset_flight(NYCWorld *world,double heading);
void nyc_world_flight_step(NYCWorld *world,double turn,double forward,double lift,double seconds);
// Game-only independent local lateral translation and yaw. Existing ABI remains valid.
void nyc_world_flight_controls(NYCWorld *world,double turn,double forward,double lateral,double lift,double seconds);
NYCFlightStats nyc_world_flight_stats(const NYCWorld *world);
// Versioned field-wise motion restore at the current observer coordinates.
// mode: 0 orbit, 1 sedan, 2 walk, 3 bicycle, 4 motorcycle, 5 helicopter.
// Probe (apply=0) is non-mutating; apply=1 rechecks resident collision.
typedef struct {
    uint32_t mode;
    double heading,speed,altitude,verticalSpeed,walkDistance,lean,wheel,crank,pitch,roll,rotor;
} NYCPlayerMotion;
uint32_t nyc_world_restore_motion(NYCWorld *world,const NYCPlayerMotion *motion,uint32_t apply);
// V15 exact-family checkpoint transaction: validate and restore the active
// road car and its suspension state together, without moving the observer.
uint32_t nyc_world_restore_road_family(NYCWorld *world,uint32_t family,uint32_t profileRevision,
    const NYCPlayerMotion *motion,const NYCDriveContinuation *dynamics,uint32_t apply);
void nyc_world_trim(NYCWorld *world);
// Reversible pressure mode. 0 normal, 1 suppress prediction/cache, 2 active only.
void nyc_world_set_pressure(NYCWorld *world,uint32_t level);
NYCWorldStats nyc_world_stats(const NYCWorld *world);
uint32_t nyc_world_copy_tiles(const NYCWorld *world, NYCTile *out, uint32_t capacity);
// Native local traffic. Directed lanes, inferred signals and bounded population.
typedef struct NYCTraffic NYCTraffic;
typedef struct { float x,z,dx,dz,length; } NYCLane;
typedef struct { float x,z,heading,speed; uint32_t id,lane; } NYCTrafficPose;
enum { NYC_TRAFFIC_CAPACITY=48 };
NYCTraffic *nyc_traffic_create(const NYCLane *lanes,uint32_t count);
typedef struct { uint32_t from,to; float x0,z0,x1,z1,x2,z2,x3,z3; } NYCLaneLink;
int nyc_traffic_set_links(NYCTraffic *traffic,const NYCLaneLink *links,uint32_t count);
// 0 uncontrolled, 1 red, 2 green, 3 amber; inferred signals are not real NYC timings.
enum { NYC_SIGNAL_UNCONTROLLED=0, NYC_SIGNAL_RED=1, NYC_SIGNAL_GREEN=2, NYC_SIGNAL_AMBER=3 };
typedef struct {
    uint64_t tick, redWaitTicks, congestionChoices, spawned, retired;
    uint32_t active, target, signalizedLanes, waiting;
} NYCTrafficStats;
void nyc_traffic_set_target(NYCTraffic *traffic,uint32_t target);
// 0 sedan, 1 taxi, 2 SUV, 3 bus. Stable ID-derived type, no checkpoint ABI change.
void nyc_traffic_enable_fleet(NYCTraffic *traffic,uint32_t enabled);
uint32_t nyc_traffic_vehicle_kind(uint32_t id,uint32_t enabled);
// The legacy traffic kind remains the bus/taxi/SUV dispatch contract.
// Road family is a distinct stable identity, shared with the player profile.
// Non-road legacy kinds report UINT32_MAX in family; no fake sedan identity.
typedef struct {
    uint32_t kind,family;
    double halfX,halfZ,halfTrack,halfWheelbase,wheelRadius;
    double radius,speedLimit;
} NYCTrafficVehicleSpec;
// A family bit is legal only after the caller qualifies the corresponding
// visual and physics assets. This experimental opt-in is immutable once
// a traffic world has started. Zero mask preserves historical behaviour.
uint32_t nyc_traffic_configure_road_families(NYCTraffic *traffic,uint32_t admittedMask);
uint32_t nyc_traffic_road_family_mask(const NYCTraffic *traffic);
uint32_t nyc_traffic_road_family_for_id(uint32_t id,uint32_t fleetEnabled,uint32_t admittedMask);
uint32_t nyc_traffic_vehicle_spec(const NYCTraffic *traffic,uint32_t actor,NYCTrafficVehicleSpec *out);
float nyc_traffic_vehicle_radius(const NYCTraffic *traffic,uint32_t id);
// Directed lane OD query; returns lane count including origin and destination.
// Zero = unreachable, expansion bound or output capacity exceeded; no partial path.
uint32_t nyc_traffic_route(const NYCTraffic *traffic,uint32_t from,uint32_t to,uint32_t *out,uint32_t capacity);
// Versioned bounded trip continuation; independent of the legacy car ABI.
enum { NYC_TRAFFIC_TRIP_WORD_CAPACITY=26000 };
uint32_t nyc_traffic_capture_trips(const NYCTraffic *traffic,uint32_t *out,uint32_t capacity);
int nyc_traffic_restore_trips(NYCTraffic *traffic,const uint32_t *words,uint32_t count);
uint32_t nyc_traffic_signal(const NYCTraffic *traffic,uint32_t lane);
// Copied synthetic controlled approach endpoints and states, nearest first, no internal pointers escape.
enum { NYC_TRAFFIC_SIGNAL_CAPACITY=256 };
typedef struct { float x,z,dx,dz; uint32_t lane,state; } NYCTrafficSignalPose;
uint32_t nyc_traffic_copy_signals(const NYCTraffic *traffic,double x,double z,NYCTrafficSignalPose *out,uint32_t capacity);
// Player and parked vehicle only. Replaced atomically by simulation owner.
// One player + six structural road slots + three other owned rides.
enum { NYC_TRAFFIC_OBSTACLE_CAPACITY=10 };
int nyc_traffic_set_obstacles(NYCTraffic *traffic,const NYCDynamicCircle *circles,uint32_t count);
// Single-owner crossing leases. Rebuild from active pedestrians each actor tick.
// A lease cannot be acquired while a car or an existing connector occupies it.
void nyc_traffic_clear_crossings(NYCTraffic *traffic);
int nyc_traffic_try_crossing(NYCTraffic *traffic,double ax,double az,double bx,double bz);
// Replace the complete active corridor set, or retain the previous set
// unchanged on malformed, over-capacity or occupied input. Single owner only.
enum { NYC_TRAFFIC_CROSSING_CAPACITY=96 };
typedef struct { double ax,az,bx,bz; } NYCTrafficCrossingSegment;
int nyc_traffic_replace_crossings(NYCTraffic *traffic,const NYCTrafficCrossingSegment *segments,uint32_t count);
uint32_t nyc_traffic_crossing_count(const NYCTraffic *traffic);
// Nonmutating active-lease probe: ignores old deduplication and checks
// current car/connector occupancy. Curb probe checks actual footprints.
int nyc_traffic_crossing_available(const NYCTraffic *traffic,double ax,double az,double bx,double bz);
int nyc_traffic_curb_clear(const NYCTraffic *traffic,double x,double z);
// New entrants additionally require conflicting inferred signals to be red.
// Existing active leases must use try_crossing to finish during phase changes.
int nyc_traffic_try_crossing_entry(NYCTraffic *traffic,double ax,double az,double bx,double bz);
NYCTrafficStats nyc_traffic_stats(const NYCTraffic *traffic);
uint64_t nyc_traffic_completed_turns(const NYCTraffic *traffic);
uint32_t nyc_traffic_peak_concurrent_turns(const NYCTraffic *traffic);
void nyc_traffic_destroy(NYCTraffic *traffic);
void nyc_traffic_step(NYCTraffic *traffic,double x,double z,double seconds);
uint32_t nyc_traffic_copy(const NYCTraffic *traffic,NYCTrafficPose *out,uint32_t capacity);
// Read-only presentation phase derived from authoritative remaining dwell ticks.
float nyc_traffic_bus_door(const NYCTraffic *traffic,uint32_t actor);
// Active amber indicator: 0 off, 1 model +X, 2 model -X.
// Derived from committed or uniquely planned connector and simulation clock.
uint32_t nyc_traffic_indicator(const NYCTraffic *traffic,uint32_t actor);
// Remaining service dwell ticks (zero while driving). Read only.
uint32_t nyc_traffic_bus_dwell(const NYCTraffic *traffic,uint32_t actor);
// Exact authored service identity. No inference from geographic proximity.
// Zero for unassigned, legacy or non-service routes; output untouched on failure.
typedef struct {
    uint32_t originLane,destinationLane,currentLane,cursor,count,dwell;
} NYCTransitServicePose;
int nyc_traffic_bus_service(const NYCTraffic *traffic,uint32_t actor,NYCTransitServicePose *out);
// Experimental single-player passenger lease, owned by the simulation thread.
// The caller must separately verify world clearance and NPC seat occupancy.
// A successful lease pins this actor against distance retirement; it does not
// itself move the player. No raw internal pointer or checkpoint extension.
enum {
    NYC_PASSENGER_OK=0, NYC_PASSENGER_INVALID=1, NYC_PASSENGER_BUSY=2,
    NYC_PASSENGER_NOT_FOUND=3, NYC_PASSENGER_WRONG_SERVICE=4,
    NYC_PASSENGER_DOORS_CLOSED=5, NYC_PASSENGER_TOO_FAR=6,
    NYC_PASSENGER_STALE=7
};
typedef struct {
    uint32_t actor,seat,originLane,destinationLane,currentLane,dwell,atDestination;
    uint64_t token,tick;
    double x,z,heading,speed,seatX,seatZ,doorX,doorZ;
} NYCTransitPassengerPose;
// Admission uses exact service direction and fully open doors, plus the
// caller's current pedestrian position. Seat is an index into the existing
// twelve cabin standing slots. Output and ownership are unchanged on failure.
uint32_t nyc_traffic_passenger_board(NYCTraffic *traffic,uint32_t actor,
    uint32_t originLane,uint32_t destinationLane,uint32_t seat,
    double playerX,double playerZ,NYCTransitPassengerPose *out);
// Copy the current seat and curb-door anchors for the leased actor.
uint32_t nyc_traffic_passenger_pose(const NYCTraffic *traffic,uint64_t token,NYCTransitPassengerPose *out);
// Probe or commit release only while stopped with open doors at a served stop.
// Caller must prove the exterior egress is clear before committing.
uint32_t nyc_traffic_passenger_exit(NYCTraffic *traffic,uint64_t token,uint32_t apply,NYCTransitPassengerPose *out);
// Lifecycle recovery only; not a gameplay exit. Never moves the player.
int nyc_traffic_passenger_abort(NYCTraffic *traffic,uint64_t token);
// Experimental world attachment. Feed only a same-owner traffic lease pose.
// Probe (apply=0) never mutates; commit repeats all relevant checks.
// Attach/follow/exit report NYC_DRIVE_* ground and collision statuses.
uint32_t nyc_world_passenger_attach(NYCWorld *world,const NYCTransitPassengerPose *pose,uint32_t apply);
uint32_t nyc_world_passenger_follow(NYCWorld *world,const NYCTransitPassengerPose *pose,uint32_t apply);
uint32_t nyc_world_passenger_exit(NYCWorld *world,const NYCTransitPassengerPose *pose,double x,double z,uint32_t apply);
uint64_t nyc_world_passenger_token(const NYCWorld *world);
// Compiled offline curb-matched stops. Install before any actors are admitted.
typedef struct {uint32_t lane; double s;} NYCTransitStop;
int nyc_traffic_set_transit_stops(NYCTraffic *traffic,const NYCTransitStop *stops,uint32_t count);
// Encoded fixed directed service legs: [version, count, length, lane..., length, lane...].
int nyc_traffic_set_transit_lines(NYCTraffic *traffic,const uint32_t *words,uint32_t count);
// Field-wise checkpoint ABI, not a raw memory dump. Restore only on matching
// validated lane/link pack; all validation precedes mutation.
typedef struct {uint64_t tick,turns,cursor;uint32_t nextID,junctionCursor,target;} NYCTrafficCheckpointMeta;
typedef struct {uint32_t slot,id,lane,terminalTicks;int32_t link;double s,speed,progress;} NYCTrafficCheckpointCar;
uint32_t nyc_traffic_capture(const NYCTraffic *traffic,NYCTrafficCheckpointMeta *meta,NYCTrafficCheckpointCar *out,uint32_t capacity);
int nyc_traffic_restore(NYCTraffic *traffic,const NYCTrafficCheckpointMeta *meta,const NYCTrafficCheckpointCar *cars,uint32_t count);
// Separate versioned policy envelope: never restore experimental road
// families through a legacy checkpoint without the original admission mask.
typedef struct {uint32_t schema,legacyFleetEnabled,roadFamilyMask;} NYCTrafficFleetPolicy;
uint32_t nyc_traffic_capture_fleet(const NYCTraffic *traffic,NYCTrafficFleetPolicy *policy,
    NYCTrafficCheckpointMeta *meta,NYCTrafficCheckpointCar *out,uint32_t capacity);
int nyc_traffic_restore_fleet(NYCTraffic *traffic,const NYCTrafficFleetPolicy *policy,
    const NYCTrafficCheckpointMeta *meta,const NYCTrafficCheckpointCar *rows,uint32_t count);
#ifdef __cplusplus
}
#endif
#endif
