// C++ testbench for VX_mem_agent (EXTROM + byte-granular overlay).
#include "VVX_mem_agent.h"
#include "verilated.h"

#include <cstdio>
#include <cstring>
#include <cstdint>

#define LATENCY 8

static VVX_mem_agent* dut;
static int errors = 0;
static int fails = 0;

static void tick() {
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void set512(VlWide<16>& w, const uint8_t* b) {
    for (int i = 0; i < 16; ++i)
        w[i] = (uint32_t)b[i*4] | ((uint32_t)b[i*4+1] << 8) |
               ((uint32_t)b[i*4+2] << 16) | ((uint32_t)b[i*4+3] << 24);
}
static void get512(const VlWide<16>& w, uint8_t* b) {
    for (int i = 0; i < 16; ++i) {
        b[i*4]   = w[i] & 0xff;
        b[i*4+1] = (w[i] >> 8) & 0xff;
        b[i*4+2] = (w[i] >> 16) & 0xff;
        b[i*4+3] = (w[i] >> 24) & 0xff;
    }
}

static void check_byte(int sector, int idx, uint8_t got, uint8_t want) {
    if (got != want) {
        printf("FAIL sector %d byte %d: got %02x want %02x\n", sector, idx, got, want);
        errors++;
    }
}

static void dev_read(uint32_t sector, uint16_t tag, uint8_t* out, int* lat) {
    dut->req_valid = 1;
    dut->req_rw = 0;
    dut->req_addr = sector;
    dut->req_tag = tag;
    dut->req_byteen = ~0ull;
    tick();                    // acceptance edge
    dut->req_valid = 0;
    int c = 0;
    while (!dut->rsp_valid && c < 200) {
        tick(); c++;
    }
    *lat = c + 1;
    get512(dut->rsp_data, out);
    if (dut->rsp_tag != tag) {
        printf("FAIL tag: got %03x want %03x\n", dut->rsp_tag, tag);
        errors++;
    }
    tick();                    // consume
    int n = 0;
    while (dut->rsp_valid && n++ < 10) tick();   // drain any residual response
}

static void dev_write(uint32_t sector, uint64_t byteen, const uint8_t* data) {
    dut->req_valid = 1;
    dut->req_rw = 1;
    dut->req_addr = sector;
    dut->req_byteen = byteen;
    set512(dut->req_data, data);
    tick();
    dut->req_valid = 0;
    dut->req_byteen = 0;
    tick();
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    dut = new VVX_mem_agent;

    dut->rsp_ready = 1;
    dut->reset = 1;
    tick(); tick();
    dut->reset = 0;

    uint8_t d[64];
    int lat = 0;

    // 1. table: sector 0 = floats 1..16
    dev_read(0, 0x100, d, &lat);
    if (lat != LATENCY) { printf("FAIL latency %d\n", lat); errors++; }
    for (int i = 0; i < 16; ++i) {
        float f; memcpy(&f, d + i*4, 4);
        if (f != (float)(i+1)) { printf("FAIL A[%d]=%f\n", i, f); errors++; }
    }

    // 2. table: sector 16 = floats 100..115
    dev_read(16, 0x101, d, &lat);
    for (int i = 0; i < 16; ++i) {
        float f; memcpy(&f, d + i*4, 4);
        if (f != (float)(100+i)) { printf("FAIL B[%d]=%f\n", i, f); errors++; }
    }

    // 3. overlay: full-sector write to 32, read back
    memset(d, 0xA5, 64);
    dev_write(32, ~0ull, d);
    dev_read(32, 0x102, d, &lat);
    for (int i = 0; i < 64; ++i) check_byte(32, i, d[i], 0xA5);

    // 4. partial byte write to 33: only byte0 dirty, rest come from table (0)
    uint8_t w[64]; memset(w, 0, 64); w[0] = 0x5A;
    dev_write(33, 1ull << 0, w);
    dev_read(33, 0x103, d, &lat);
    check_byte(33, 0, d[0], 0x5A);
    for (int i = 1; i < 64; ++i) check_byte(33, i, d[i], 0x00);

    // 5. partial write to a table sector: overlay bytes win, table bytes stay
    memset(w, 0, 64); w[0]=0xDE; w[1]=0xAD; w[2]=0xBE; w[3]=0xEF;
    dev_write(0, 0xF, w);
    dev_read(0, 0x104, d, &lat);
    check_byte(0, 0, d[0], 0xDE);
    check_byte(0, 1, d[1], 0xAD);
    check_byte(0, 2, d[2], 0xBE);
    check_byte(0, 3, d[3], 0xEF);
    for (int i = 4; i < 16; ++i) {
        float f; memcpy(&f, d + i*4, 4);
        if (f != (float)(i+1)) { printf("FAIL merged A[%d]=%f\n", i, f); errors++; }
    }

    // 6. back-to-back reads: two accepts on consecutive cycles must return
    // their own data in order (address/data/tag stay aligned while pipelined).
    {
        uint8_t x[64]; memset(x, 0x11, 64); dev_write(48, ~0ull, x);
        memset(x, 0x22, 64); dev_write(49, ~0ull, x);
        dut->req_valid = 1; dut->req_rw = 0; dut->req_byteen = ~0ull;
        dut->req_addr = 48; dut->req_tag = 0x110; tick();
        dut->req_addr = 49; dut->req_tag = 0x111; tick();
        dut->req_valid = 0;
        int got = 0, c = 0;
        while (got < 2 && c < 60) {
            tick(); c++;
            if (dut->rsp_valid) {
                get512(dut->rsp_data, d);
                uint16_t want_tag = got == 0 ? 0x110 : 0x111;
                unsigned want_byte = got == 0 ? 0x11 : 0x22;
                unsigned w0 = *(unsigned*)d;
                if (dut->rsp_tag != want_tag) { printf("FAIL b2b tag[%d]=%03x\n", got, (unsigned)dut->rsp_tag); errors++; }
                if (w0 != 0x01010101u * want_byte) {
                    printf("FAIL b2b data[%d]=%08x want %02x per byte\n", got, w0, want_byte);
                    errors++;
                }
                got++;
            }
        }
        if (got != 2) { printf("FAIL b2b responses=%d\n", got); errors++; }
    }

    // 7. write interleaved with two back-to-back reads: a posted write must
    // not disturb the in-flight read pipeline.
    {
        uint8_t w2[64]; memset(w2, 0, 64); w2[0] = 0x99;
        dev_write(52, 1ull << 0, w2);
        dut->req_valid = 1; dut->req_rw = 0; dut->req_byteen = ~0ull;
        dut->req_addr = 52; dut->req_tag = 0x120; tick();
        dut->req_addr = 0;  dut->req_tag = 0x121; tick();
        dut->req_valid = 0;
        int got = 0, c = 0;
        while (got < 2 && c < 60) {
            tick(); c++;
            if (dut->rsp_valid) {
                get512(dut->rsp_data, d);
                if (got == 0) {
                    if (dut->rsp_tag != 0x120) { printf("FAIL wi tag=%03x\n", (unsigned)dut->rsp_tag); errors++; }
                    if ((unsigned char)d[0] != 0x99) { printf("FAIL wi byte0=%02x\n", d[0]); errors++; }
                    for (int i = 1; i < 64; ++i) if (d[i]) { printf("FAIL wi byte%d=%02x\n", i, d[i]); errors++; }
                } else {
                    if (dut->rsp_tag != 0x121) { printf("FAIL wi tag2=%03x\n", (unsigned)dut->rsp_tag); errors++; }
                    unsigned w0 = *(unsigned*)d;
                    if (w0 != 0xefbeaddeu) { printf("FAIL wi merged=%08x\n", w0); errors++; }
                }
                got++;
            }
        }
        if (got != 2) { printf("FAIL wi responses=%d\n", got); errors++; }
    }

    if (errors == 0) printf("PASS\n");
    else printf("FAILED: %d errors\n", errors);
    dut->final();
    delete dut;
    return errors ? 1 : 0;
}
