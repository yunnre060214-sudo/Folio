#include "FolioInflate.h"
#include <zlib.h>

int folio_inflate(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_size) {
    z_stream stream = {0};
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return 0;
    uint8_t empty = 0;
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_size;
    stream.next_out = output_size == 0 ? &empty : output;
    stream.avail_out = (uInt)(output_size == 0 ? 1 : output_size);
    int status = inflate(&stream, Z_FINISH);
    int valid = status == Z_STREAM_END && stream.total_out == output_size && stream.avail_in == 0;
    inflateEnd(&stream);
    return valid;
}

uint32_t folio_crc32(const uint8_t *input, size_t size) {
    return (uint32_t)crc32(0L, input, (uInt)size);
}
