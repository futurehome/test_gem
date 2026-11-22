// Deterministic C++ unit test for VX_mem_model (no timing, clock driven here).
#include "VVX_mem_model.h"
#include "verilated.h"

// Verilator represents 512-bit ports as VlWide<16> (16 x 32-bit words).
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

#define LATENCY 8
#include "verilated.h"

#include <cstdio>
#include <cstring>

static VVX_mem_model* dut;
static int errors = 0;

static void tick() {
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void check(bool ok, const char* what) {
    if (!ok) { printf("FAIL: %s\n", what); errors++; }
}

static void host_write(uint32_t sector, uint64_t be, const uint8_t* bytes) {
    dut->host_wr_valid = 1;
    dut->host_wr_sector = sector;
    dut->host_wr_byteen = be;
    set512(dut->host_wr_data, bytes);
    tick();
    dut->host_wr_valid = 0;
    dut->host_wr_byteen = 0;
}

static void dev_read(uint32_t sector, uint16_t tag, uint8_t* out, int* latency,
                     bool stall_rsp = false) {
    dut->dev_req_valid = 1;
    dut->dev_req_rw = 0;
    dut->dev_req_addr = sector;
    dut->dev_req_tag = tag;
    dut->dev_req_byteen = ~0ull;
    tick();
    dut->dev_req_valid = 0;
    int c = 0;
    while (!dut->dev_rsp_valid) { tick(); if (++c > 200) break; }
    *latency = c + 1;
    get512(dut->dev_rsp_data, out);
    check(dut->dev_rsp_tag == tag, "response tag");
    if (!stall_rsp) { tick(); }
}

static void dev_write(uint32_t sector, uint64_t be, const uint8_t* bytes, uint16_t tag) {
    dut->dev_req_valid = 1;
    dut->dev_req_rw = 1;
    dut->dev_req_addr = sector;
    dut->dev_req_tag = tag;
    dut->dev_req_byteen = be;
    set512(dut->dev_req_data, bytes);
    tick();
    dut->dev_req_valid = 0;
    dut->dev_req_byteen = 0;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    dut = new VVX_mem_model;

    dut->reset = 1;
    dut->dev_rsp_ready = 1;
    tick(); tick();
    dut->reset = 0;

    uint8_t a[64], b[64], got[64];
    memset(a, 0, 64); memset(b, 0, 64);
    for (int i = 0; i < 4; ++i) a[i] = 0xDD - i;      // low 4 bytes
    for (int i = 0; i < 64; ++i) b[i] = 0xF0 - i;     // full sector

    host_write(0, 0xF, a);
    host_write(1, ~0ull, b);

    int lat = 0;
    memset(got, 0xAA, 64);
    dev_read(0, 0x123, got, &lat);
    printf("DBG latency=%d expected=%d\n", lat, LATENCY);
    check(lat == LATENCY, "read latency");
    for (int i = 0; i < 64; ++i) {
        uint8_t want = (i < 4) ? a[i] : 0;
        if (got[i] != want) { printf("FAIL sector0 byte %d got %02x want %02x\n", i, got[i], want);
                              errors++; break; }
    }

    dev_read(1, 0x001, got, &lat);
    check(memcmp(got, b, 64) == 0, "sector1 full pattern");

    uint8_t w[64]; memset(w, 0, 64); w[5] = 0x5A;
    dev_write(2, 1ull << 5, w, 0x200);
    dev_read(2, 0x002, got, &lat);
    for (int i = 0; i < 64; ++i) {
        uint8_t want = (i == 5) ? 0x5A : 0;
        if (got[i] != want) { printf("FAIL sector2 byte %d got %02x want %02x\n", i, got[i], want);
                              errors++; break; }
    }

    // back-to-back reads: in-order responses, valid held until ready
    auto issue_read = [&](uint32_t sector, uint16_t tag) {
        dut->dev_req_valid = 1;
        dut->dev_req_rw = 0;
        dut->dev_req_addr = sector;
        dut->dev_req_tag = tag;
        dut->dev_req_byteen = ~0ull;
        int n = 0;
        while (!dut->dev_req_ready && n++ < 200) tick();
        tick();                 // acceptance edge
        dut->dev_req_valid = 0;
    };
    issue_read(1, 0x301);
    issue_read(0, 0x302);

    int n = 0;
    while (!dut->dev_rsp_valid && n++ < 200) tick();
    check(dut->dev_rsp_tag == 0x301, "ordered response 1 tag");
    { uint8_t r1[64]; get512(dut->dev_rsp_data, r1);
      check(r1[0] == b[0], "ordered response 1 data"); }
    tick();
    n = 0;
    while (!dut->dev_rsp_valid && n++ < 200) tick();
    check(dut->dev_rsp_tag == 0x302, "ordered response 2 tag");

    if (errors == 0) printf("PASS\n");
    else printf("FAILED: %d errors\n", errors);
    dut->final();
    delete dut;
    return errors ? 1 : 0;
}
