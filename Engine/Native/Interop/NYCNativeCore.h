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
void nyc_world_step(NYCWorld *world, double inputX, double inputZ, double seconds);
void nyc_world_trim(NYCWorld *world);
NYCWorldStats nyc_world_stats(const NYCWorld *world);
uint32_t nyc_world_copy_tiles(const NYCWorld *world, NYCTile *out, uint32_t capacity);
#ifdef __cplusplus
}
#endif
#endif
