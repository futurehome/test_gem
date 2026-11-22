module VX_commit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_commit_if      commit_if [NUM_EX_UNITS * 1],
    VX_writeback_if  writeback_if  [1],
    VX_commit_sched_if commit_sched_if
);
    localparam OUT_DATAW = $bits(commit_t);
    VX_commit_if commit_arb_if[1]();
    wire [1-1:0] committed_warps;
    wire [1-1:0][PER_ISSUE_WARPS-1:0] commit_eop_wis;
    for (genvar i = 0; i < 1; ++i) begin : g_commit_arbs
        wire [NUM_EX_UNITS-1:0]            valid_in;
        wire [NUM_EX_UNITS-1:0][PER_ISSUE_WARPS+OUT_DATAW-1:0] data_in;
        wire [NUM_EX_UNITS-1:0]            ready_in;
        for (genvar j = 0; j < NUM_EX_UNITS; ++j) begin : g_data_in
            wire [PER_ISSUE_WARPS-1:0] eop_wis = PER_ISSUE_WARPS'(commit_if[j * 1 + i].data.eop)
                                              << wid_to_wis(commit_if[j * 1 + i].data.wid);
            assign valid_in[j] = commit_if[j * 1 + i].valid;
            assign data_in[j]  = {eop_wis, commit_if[j * 1 + i].data};
            assign commit_if[j * 1 + i].ready = ready_in[j];
        end
        VX_stream_arb #(
            .NUM_INPUTS (NUM_EX_UNITS),
            .DATAW      (PER_ISSUE_WARPS + OUT_DATAW),
            .ARBITER    ("P"),
            .OUT_BUF    (1)
        ) commit_arb (
            .clk        (clk),
            .reset      (reset),
            .valid_in   (valid_in),
            .ready_in   (ready_in),
            .data_in    (data_in),
            .data_out   ({commit_eop_wis[i], commit_arb_if[i].data}),
            .valid_out  (commit_arb_if[i].valid),
            .ready_out  (commit_arb_if[i].ready),
            . sel_out ()
        );
        wire commit_arb_fire = commit_arb_if[i].valid && commit_arb_if[i].ready;
        assign committed_warps[i] = commit_arb_fire && commit_arb_if[i].data.eop;
    end
    wire [1-1:0][NW_WIDTH-1:0] committed_slot_wid;
    for (genvar i = 0; i < 1; ++i) begin : g_committed_wid
        assign committed_slot_wid[i] = commit_arb_if[i].data.wid;
    end
    logic [4-1:0] committed_warp_mask;
    wire  [4-1:0] committed_warp_mask_r;
    always_comb begin
        committed_warp_mask = '0;
        for (integer i = 0; i < 1; ++i) begin
            if (committed_warps[i]) begin
                committed_warp_mask[committed_slot_wid[i]] = 1'b1;
            end
        end
    end
    VX_pipe_register #( 
        .DATAW  ($bits(committed_warp_mask_r)), 
        .RESETW ($bits(committed_warp_mask_r)), 
        .DEPTH  (1) 
    ) __buffer_ex0 ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (committed_warp_mask), 
        .data_out (committed_warp_mask_r) 
    );
    assign commit_sched_if.committed_warps = committed_warp_mask_r;
    for (genvar i = 0; i < 1; ++i) begin : g_writeback
        wire [XLENB_W-1:0] bytesel_size = commit_arb_if[i].data.bytesel[BYTESEL_BITS-1 -: XLENB_W];
        wire [XLENB_W-1:0] bytesel_off  = commit_arb_if[i].data.bytesel[0 +: XLENB_W];
        wire [4-1:0][32-1:0] writeback_data;
        wire [4-1:0][XLENB-1:0] writeback_byteen;
        wire [XLENB-1:0] size_mask = (bytesel_size == XLENB_W'(7)) ? XLENB'(255) :
                                     (bytesel_size == XLENB_W'(6)) ? XLENB'(127) :
                                     (bytesel_size == XLENB_W'(5)) ? XLENB'(63)  :
                                     (bytesel_size == XLENB_W'(4)) ? XLENB'(31)  :
                                     (bytesel_size == XLENB_W'(3)) ? XLENB'(15)  :
                                     (bytesel_size == XLENB_W'(2)) ? XLENB'(7)   :
                                     (bytesel_size == XLENB_W'(1)) ? XLENB'(3)   : XLENB'(1);
        wire [XLENB-1:0] base_byteen = size_mask << bytesel_off;
        for (genvar lane = 0; lane < 4; ++lane) begin : g_bytesel
            assign writeback_data[lane] = commit_arb_if[i].data.data[lane] << (8 * bytesel_off);
            assign writeback_byteen[lane] = commit_arb_if[i].data.tmask[lane] ? base_byteen : '0;
        end
        assign writeback_if[i].valid     = commit_arb_if[i].valid;
        assign writeback_if[i].data.uuid = commit_arb_if[i].data.uuid;
        assign writeback_if[i].data.wis  = wid_to_wis(commit_arb_if[i].data.wid);
        assign writeback_if[i].data.eop_wis = commit_eop_wis[i];
        assign writeback_if[i].data.cta_id = commit_arb_if[i].data.cta_id;
        assign writeback_if[i].data.sid  = commit_arb_if[i].data.sid;
        assign writeback_if[i].data.PC   = commit_arb_if[i].data.PC;
        assign writeback_if[i].data.tmask= commit_arb_if[i].data.tmask;
        assign writeback_if[i].data.wb   = commit_arb_if[i].data.wb;
        assign writeback_if[i].data.wr_xregs = commit_arb_if[i].data.wr_xregs;
        assign writeback_if[i].data.rd   = commit_arb_if[i].data.rd;
        assign writeback_if[i].data.byteen = writeback_byteen;
        assign writeback_if[i].data.data = writeback_data;
        assign writeback_if[i].data.sop  = commit_arb_if[i].data.sop;
        assign writeback_if[i].data.eop  = commit_arb_if[i].data.eop;
        assign commit_arb_if[i].ready    = 1;
    end
endmodule
