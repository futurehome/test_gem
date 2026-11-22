`include "VX_define.vh"

// RTL stimulus/memory agent for GEM.
//
// Sits in the same netlist as the DUT (synthesized together) and answers the
// device memory bus cycle by cycle:
//   - reads: overlay (dirty sectors) first, otherwise the external read-only
//     table ($GEM_EXTROM_ in synthesis, VX_extrom_sim in simulation)
//   - writes: posted into the overlay (byte enabled), the table stays read-only
//   - in-order responses with a fixed latency, tag passthrough
//
// The overlay exists because the table has no write port; kernels write dst /
// stack / heap. A sector becomes "dirty" on its first write and is served from
// the overlay afterwards.
module VX_mem_agent #(
    parameter SECTORS = 512,     // overlay coverage: 512 x 64B = 32 KiB
    parameter LATENCY = 8,
    parameter `STRING EXTROM_FILE = "extrom.hex"
) (
    input  wire         clk,
    input  wire         reset,

    input  wire         req_valid,
    input  wire         req_rw,
    input  wire [63:0]  req_byteen,
    input  wire [25:0]  req_addr,
    input  wire [511:0] req_data,
    input  wire [11:0]  req_tag,
    output wire         req_ready,

    output wire         rsp_valid,
    output wire [511:0] rsp_data,
    output wire [11:0]  rsp_tag,
    input  wire         rsp_ready
);
    localparam NSTAGE = (LATENCY > 2) ? LATENCY - 2 : 1;

    // ---- overlay storage: 16 x (SECTORS x 32b) ------------------------------
    reg [31:0] ovl [0:16*SECTORS-1];
    // Byte-granular dirty bits: a sector's unwritten bytes still come from the
    // table, so a partial write does not lose the rest of the line.
    reg [63:0] dirty [0:SECTORS-1];

    // ---- read pipeline ------------------------------------------------------
    reg [25:0]  addr_q;

    reg [511:0] ext_q;
    reg [511:0] ovl_q;

    // Per-request context carried alongside the 2-cycle table/overlay lookup,
    // so back-to-back accepts keep their own tag and dirty mask.
    reg         pv0, pv1;
    reg [11:0]  ptag0, ptag1;
    reg [63:0]  pdirty0, pdirty1;

    reg              pend_valid [0:NSTAGE-1];
    reg [511:0]      pend_data  [0:NSTAGE-1];
    reg [11:0]       pend_tag   [0:NSTAGE-1];

    integer i, s;

    // ---- table read ---------------------------------------------------------
`ifdef SIMULATION
    wire [511:0] ext_data;
    VX_extrom_sim #(
        .WORDS (512)
    ) extrom (
        .addr (addr_q),
        .data (ext_data)
    );

    always @(posedge clk) begin
        ext_q <= ext_data;
    end
`else
    // 16 x 32-bit slices: table word = sector * 16 + slice.
    wire [511:0] ext_data;
    genvar g;
    for (g = 0; g < 16; g = g + 1) begin : g_ext
        \$GEM_EXTROM_ rom (
            .ADDR  ({(addr_q * 16) + g}),
            .RDATA (ext_data[g*32 +: 32])
        );
    end

    always @(posedge clk) begin
        ext_q <= ext_data;
    end
`endif

    // Overlay read: synchronous, one cycle after the address is registered.
    always @(posedge clk) begin
        for (s = 0; s < 16; s = s + 1) begin
            ovl_q[s*32 +: 32] <= ovl[s*SECTORS + addr_q];
        end
    end

    // ---- accept -------------------------------------------------------------
    assign req_ready = reset || !pend_valid[NSTAGE-1] || rsp_ready;

    wire accept = req_valid && req_ready;

    always @(posedge clk) begin
        if (reset) begin
            addr_q  <= 0;
            pv0     <= 0;
            pv1     <= 0;
            ptag0   <= 0;
            ptag1   <= 0;
            pdirty0 <= 0;
            pdirty1 <= 0;
            for (i = 0; i < NSTAGE; i = i + 1) begin
                pend_valid[i] <= 0;
                pend_data[i]  <= 0;
                pend_tag[i]   <= 0;
            end
            for (s = 0; s < SECTORS; s = s + 1) begin
                dirty[s] <= 0;
            end
        end else begin
            // T: accept + write into the overlay
            if (accept && !req_rw) begin
                addr_q  <= req_addr;
                pv0     <= 1'b1;
                ptag0   <= req_tag;
                pdirty0 <= dirty[req_addr];
            end else begin
                pv0     <= 1'b0;
            end

            if (accept && req_rw) begin
                // Word-level OR: per-bit nonblocking updates into an unpacked
                // array element are not reliably applied by all simulators.
                dirty[req_addr] <= dirty[req_addr] | req_byteen;
                for (s = 0; s < 64; s = s + 1) begin
                    if (req_byteen[s])
                        ovl[(s/4)*SECTORS + req_addr][(s%4)*8 +: 8] <= req_data[s*8 +: 8];
                end
            end

            pv1     <= pv0;
            ptag1   <= ptag0;
            pdirty1 <= pdirty0;

            // shift the response pipeline
            for (i = NSTAGE-1; i > 0; i = i - 1) begin
                pend_valid[i] <= pend_valid[i-1];
                pend_data[i]  <= pend_data[i-1];
                pend_tag[i]   <= pend_tag[i-1];
            end
            // T+3: the (valid, data) pair captured above is the stage-0 entry.
            pend_valid[0] <= pv1;
            for (s = 0; s < 64; s = s + 1)
                pend_data[0][s*8 +: 8] <= pdirty1[s] ? ovl_q[s*8 +: 8] : ext_q[s*8 +: 8];
            pend_tag[0]   <= ptag1;
        end
    end

    assign rsp_valid = pend_valid[NSTAGE-1];
    assign rsp_data  = pend_data[NSTAGE-1];
    assign rsp_tag   = pend_tag[NSTAGE-1];

endmodule
