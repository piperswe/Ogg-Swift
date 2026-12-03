// Compile this consumer unchanged against the original header and each library.
// Its binary transcript includes every page byte, packet byte, and status transition.
#include <ogg/ogg.h>
#include <assert.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void page_record(const ogg_page *page) {
    printf("page %d %d %d %d %d %ld %lld %d %ld %ld\n",
           ogg_page_version(page), ogg_page_bos(page), ogg_page_eos(page),
           ogg_page_continued(page), ogg_page_serialno(page), ogg_page_pageno(page),
           (long long)ogg_page_granulepos(page), ogg_page_packets(page),
           page->header_len, page->body_len);
    fwrite(page->header, 1, page->header_len, stdout);
    fwrite(page->body, 1, page->body_len, stdout);
}

static void feed(ogg_sync_state *sync, const unsigned char *bytes, long count) {
    char *storage = ogg_sync_buffer(sync, count);
    if (count) memcpy(storage, bytes, count);
    assert(ogg_sync_wrote(sync, count) == 0);
}

static void drain(ogg_sync_state *sync, ogg_stream_state *decoder) {
    ogg_page page;
    int status;
    while ((status = ogg_sync_pageout(sync, &page)) != 0) {
        printf("sync %d\n", status);
        if (status < 0) continue;
        printf("pagein %d\n", ogg_stream_pagein(decoder, &page));
        for (;;) {
            ogg_packet packet;
            status = ogg_stream_packetpeek(decoder, NULL);
            printf("peek %d\n", status);
            if (status == 0) break;
            if (status < 0) continue;
            assert(ogg_stream_packetpeek(decoder, &packet) == 1);
            unsigned char *borrow = packet.packet;
            assert(ogg_stream_packetout(decoder, &packet) == 1);
            assert(packet.packet == borrow);
            printf("packet %lld %lld %ld %ld %ld\n", (long long)packet.packetno,
                   (long long)packet.granulepos, packet.b_o_s, packet.e_o_s, packet.bytes);
            fwrite(packet.packet, 1, packet.bytes, stdout);
        }
    }
    printf("waiting %d\n", status);
}

static void exercise_stream(void) {
    ogg_stream_state encoder, decoder;
    ogg_sync_state sync;
    const int serial = -1879048191;
    assert(ogg_stream_init(&encoder, serial) == 0);
    assert(ogg_stream_init(&decoder, serial) == 0);
    assert(ogg_sync_init(&sync) == 0);
    assert(ogg_sync_wrote(&sync, 1) == -1);
    ogg_iovec_t oversized = {NULL, (size_t)-1};
    assert(ogg_stream_iovecin(&encoder, &oversized, 1, 0, 0) == -1);
    assert(ogg_stream_iovecin(&encoder, NULL, 1, 0, 0) == 0);
    for (int i = 0; i < 96; i++) {
        long length = i == 2 ? 140000 : (i % 9 == 0 ? 0 : i * 131 % 4096);
        unsigned char *body = malloc(length + 1);
        assert(body);
        for (long j = 0; j < length; j++) body[j] = (unsigned char)(i * 17 + j);
        long split = length / 3;
        ogg_iovec_t parts[] = {{body, split}, {body + split, length - split}};
        assert(ogg_stream_iovecin(&encoder, parts, 2, i == 95, (ogg_int64_t)i << 32) == 0);
        free(body);
        for (;;) {
            ogg_page page;
            int status = i % 11 == 1 ? ogg_stream_flush_fill(&encoder, &page, 730)
                                     : ogg_stream_pageout_fill(&encoder, &page, 1830);
            printf("emit %d\n", status);
            if (status == 0) break;
            assert(page.header == encoder.header);
            assert(page.body == encoder.body_data + encoder.body_returned - page.body_len);
            page_record(&page);
            if (ogg_page_pageno(&page) == 4) continue; // dropped page
            if (ogg_page_pageno(&page) == 7) page.header[22] ^= 42;
            feed(&sync, page.header, page.header_len);
            drain(&sync, &decoder);
            feed(&sync, page.body, page.body_len);
            drain(&sync, &decoder);
        }
    }
    printf("eos %d %d\n", ogg_stream_eos(&encoder), ogg_stream_eos(&decoder));
    assert(ogg_stream_reset_serialno(&encoder, 14) == 0 && encoder.serialno == 14);
    assert(ogg_stream_reset(&decoder) == 0 && decoder.pageno == -1);
    assert(ogg_sync_reset(&sync) == 0);
    unsigned char garbage[61] = {0};
    garbage[17] = 'O';
    feed(&sync, garbage, sizeof garbage);
    printf("seek %ld\n", ogg_sync_pageseek(&sync, NULL));
    printf("seek %ld\n", ogg_sync_pageseek(&sync, NULL));
    assert(ogg_sync_clear(&sync) == 0);
    assert(ogg_stream_clear(&encoder) == 0 && ogg_stream_check(&encoder) == -1);
    assert(ogg_stream_clear(&decoder) == 0);
}

static void exercise_bits(void) {
    oggpack_buffer b, r;
    unsigned char source[80];
    for (int i = 0; i < 80; i++) source[i] = (unsigned char)(i ^ 0xed);
    for (int msb = 0; msb < 2; msb++) {
        void (*writebits)(oggpack_buffer *, unsigned long, int) = msb ? oggpackB_write : oggpack_write;
        (msb ? oggpackB_writeinit : oggpack_writeinit)(&b);
        for (int i = 0; i < 513; i++) writebits(&b, (unsigned long)i * 0x9e3779b9, i % 33);
        (msb ? oggpackB_writetrunc : oggpack_writetrunc)(&b, 1987);
        (msb ? oggpackB_writecopy : oggpack_writecopy)(&b, source, 623);
        (msb ? oggpackB_writealign : oggpack_writealign)(&b);
        printf("bits %ld %ld %ld\n", oggpack_bits(&b), oggpack_bytes(&b), b.storage);
        fwrite(b.buffer, 1, oggpack_bytes(&b), stdout);
        (msb ? oggpackB_readinit : oggpack_readinit)(&r, b.buffer, (int)oggpack_bytes(&b));
        for (int i = 0; i < 200; i++) {
            int width = i % 33;
            long look = (msb ? oggpackB_look : oggpack_look)(&r, width);
            long read = (msb ? oggpackB_read : oggpack_read)(&r, width);
            printf("read %ld %ld %ld %d\n", look, read, r.endbyte, r.endbit);
        }
        (msb ? oggpackB_writeclear : oggpack_writeclear)(&b);
    }
}

int main(void) {
    exercise_bits();
    exercise_stream();
    ogg_stream_state *stream = malloc(sizeof *stream);
    ogg_sync_state *sync = malloc(sizeof *sync);
    ogg_packet packet = {0};
    packet.packet = malloc(32);
    assert(stream && sync && packet.packet);
    ogg_packet_clear(&packet);
    assert(!packet.packet);
    assert(ogg_stream_init(stream, 77) == 0 && ogg_stream_destroy(stream) == 0);
    assert(ogg_sync_init(sync) == 0 && ogg_sync_destroy(sync) == 0);
    return ferror(stdout) ? 1 : 0;
}
