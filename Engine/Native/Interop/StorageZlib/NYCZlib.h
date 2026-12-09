#ifndef NYC_STORAGE_ZLIB_H
#define NYC_STORAGE_ZLIB_H
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <zlib.h>

/* Exact RFC1950 decode, no output beyond the caller's authenticated span.
 * Require stream end, checksum verification and complete input consumption.
 * This wrapper is separate from the active native physics bridge. */
static inline int nyc_storage_inflate_exact(const uint8_t *source, uint32_t source_size,
                                            uint8_t *target, uint32_t target_size) {
    if (!source || !target || source_size == 0 || target_size == 0 ||
        source_size > 8u*1024u*1024u || target_size > 8u*1024u*1024u) return 0;
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)source;
    stream.avail_in = source_size;
    stream.next_out = (Bytef *)target;
    stream.avail_out = target_size;
    if (inflateInit(&stream) != Z_OK) return 0;
    int status = inflate(&stream, Z_FINISH);
    int ok = status == Z_STREAM_END &&
        stream.total_in == source_size && stream.total_out == target_size &&
        stream.avail_in == 0;
    if (inflateEnd(&stream) != Z_OK) ok = 0;
    return ok;
}
#endif
