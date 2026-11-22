module VX_tlb_mshr import VX_tlb_pkg::*; #(
    parameter NUM_REQS   = 1,
    parameter MSHR_SIZE  = 4,
    parameter QDATA_W    = 1,
    parameter QDEPTH     = 2,
    parameter DEDUP_LIVE_EXCLUDES_FAULT = 0,
    parameter ID_WIDTH   = $clog2(MSHR_SIZE)
) (
    input wire clk,
    input wire reset,
    input  wire [NUM_REQS-1:0][TLB_VPN_WIDTH-1:0] probe_vpn,
    output wire [NUM_REQS-1:0]                     probe_match,
    input  wire                             alloc_valid,
    input  wire [TLB_VPN_WIDTH-1:0]         alloc_vpn,
    input  tlb_access_e                     alloc_access,
    input  wire                             alloc_amo,
    input  wire [((($clog2(NUM_REQS)) > 0) ? ($clog2(NUM_REQS)) : 1)-1:0] alloc_lane,
    input  wire [QDATA_W-1:0]               alloc_qdata,
    output wire                             alloc_ready,
    output wire                       issue_valid,
    output wire [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   issue_slot,
    output tlb_access_e               issue_access,
    output wire                       issue_amo,
    output wire [TLB_VPN_WIDTH-1:0]   issue_vpn,
    input  wire                       issue_ready,
    input  wire                       fill_valid,
    input  wire [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   fill_slot,
    input  wire                       fill_fault,
    input  wire [TLB_LEVEL_WIDTH-1:0] fill_level,
    input  wire [TLB_PPN_WIDTH-1:0]   fill_ppn,
    input  wire [TLB_FLAGS_WIDTH-1:0] fill_flags,
    output wire                       fill_ready,
    output wire                       install_valid,
    output tlb_entry_t                install_entry,
    output wire                       fault_valid,
    output wire [TLB_VPN_WIDTH-1:0]   fault_vpn,
    output tlb_access_e               fault_access,
    output wire                       drain_valid,
    output wire [QDATA_W-1:0]         drain_qdata,
    output wire                       drain_fault,
    output wire [TLB_PPN_WIDTH-1:0]   drain_ppn,
    output wire [TLB_LEVEL_WIDTH-1:0] drain_level,
    output wire [TLB_FLAGS_WIDTH-1:0] drain_flags,
    input  wire                       drain_ready,
    input  wire                       flush,
    output wire                       empty
);
    localparam IDX_W     = $clog2(MSHR_SIZE);
    localparam SIZE_W    = $clog2(QDEPTH + 1);
    localparam PAYLOAD_W = TLB_PPN_WIDTH + TLB_LEVEL_WIDTH + TLB_FLAGS_WIDTH;
    reg [MSHR_SIZE-1:0]        valid_r;
    reg [MSHR_SIZE-1:0]        issued_r;
    reg [MSHR_SIZE-1:0]        filled_r;
    reg [MSHR_SIZE-1:0]        fault_r;
    reg [TLB_VPN_WIDTH-1:0]    vpn_r    [MSHR_SIZE];
    tlb_access_e               access_r [MSHR_SIZE];
    reg [MSHR_SIZE-1:0]        amo_r;
    wire [MSHR_SIZE-1:0] live = DEDUP_LIVE_EXCLUDES_FAULT ? (valid_r & ~fault_r) : valid_r;
    wire [NUM_REQS-1:0][IDX_W-1:0] probe_slot;
    for (genvar l = 0; l < NUM_REQS; ++l) begin : g_probe
        wire [MSHR_SIZE-1:0] m;
        for (genvar e = 0; e < MSHR_SIZE; ++e) begin : g_m
            assign m[e] = live[e] && (vpn_r[e] == probe_vpn[l]);
        end
        VX_priority_encoder #(
            .N (MSHR_SIZE)
        ) probe_enc (
            .data_in    (m),
            . onehot_out (),
            .index_out  (probe_slot[l]),
            .valid_out  (probe_match[l])
        );
    end
    wire             has_match  = probe_match[alloc_lane];
    wire [IDX_W-1:0] match_slot = probe_slot[alloc_lane];
    wire             has_free;
    wire [IDX_W-1:0] free_slot;
    VX_priority_encoder #(
        .N (MSHR_SIZE)
    ) free_enc (
        .data_in    (~valid_r),
        . onehot_out (),
        .index_out  (free_slot),
        .valid_out  (has_free)
    );
    wire [IDX_W-1:0] alloc_target = has_match ? match_slot : free_slot;
    localparam PW         = $clog2(QDEPTH);
    localparam POOL_DEPTH = MSHR_SIZE * QDEPTH;
    localparam POOL_AW    = IDX_W + PW;
    reg [PW-1:0]     head_r  [MSHR_SIZE];
    reg [PW-1:0]     tail_r  [MSHR_SIZE];
    reg [SIZE_W-1:0] count_r [MSHR_SIZE];
    wire [MSHR_SIZE-1:0] q_empty;
    wire [MSHR_SIZE-1:0] q_full;
    wire [MSHR_SIZE-1:0][SIZE_W-1:0] q_size;
    for (genvar e = 0; e < MSHR_SIZE; ++e) begin : g_qstat
        assign q_empty[e] = (count_r[e] == '0);
        assign q_full[e]  = (count_r[e] == SIZE_W'(QDEPTH));
        assign q_size[e]  = count_r[e];
    end
    wire [MSHR_SIZE-1:0] q_push;
    wire [MSHR_SIZE-1:0] q_pop;
    assign alloc_ready = !flush && (has_match ? !q_full[match_slot] : has_free);
    wire alloc_fire = alloc_valid && alloc_ready;
    wire [MSHR_SIZE-1:0] issue_pend = valid_r & ~issued_r;
    wire             has_issue;
    wire [IDX_W-1:0] issue_sel;
    VX_priority_encoder #(
        .N (MSHR_SIZE)
    ) issue_enc (
        .data_in    (issue_pend),
        . onehot_out (),
        .index_out  (issue_sel),
        .valid_out  (has_issue)
    );
    localparam ISSUE_W = (((ID_WIDTH) > 0) ? (ID_WIDTH) : 1) + $bits(tlb_access_e) + 1 + TLB_VPN_WIDTH;
    wire               issue_accept;
    wire [ISSUE_W-1:0] issue_din = {(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)'(issue_sel), access_r[issue_sel], amo_r[issue_sel], vpn_r[issue_sel]};
    wire [ISSUE_W-1:0] issue_dout;
    VX_pipe_buffer #(
        .DATAW (ISSUE_W),
        .DEPTH (1)
    ) issue_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (has_issue),
        .ready_in  (issue_accept),
        .data_in   (issue_din),
        .data_out  (issue_dout),
        .ready_out (issue_ready),
        .valid_out (issue_valid)
    );
    assign issue_slot   = issue_dout[ISSUE_W-1 -: (((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)];
    assign issue_access = tlb_access_e'(issue_dout[TLB_VPN_WIDTH+1 +: $bits(tlb_access_e)]);
    assign issue_amo    = issue_dout[TLB_VPN_WIDTH];
    assign issue_vpn    = issue_dout[TLB_VPN_WIDTH-1:0];
    wire issue_fire = has_issue && issue_accept;
    assign fill_ready = 1'b1;
    wire fill_fire = fill_valid && fill_ready;
    wire [IDX_W-1:0] fill_idx = fill_slot[IDX_W-1:0];
    assign install_valid = fill_fire && !fill_fault;
    assign install_entry = '{
        level: fill_level,
        vpn:   vpn_r[fill_idx],
        ppn:   fill_ppn,
        flags: fill_flags
    };
    assign fault_valid  = fill_fire && fill_fault;
    assign fault_vpn    = vpn_r[fill_idx];
    assign fault_access = access_r[fill_idx];
    wire                 drain_free;
    wire                 drain_pop;
    wire [MSHR_SIZE-1:0] fill_mask;
    reg [IDX_W-1:0] drain_sel_r;
    reg             has_drain_r;
    reg [IDX_W-1:0] drain_rr_r;
    for (genvar e = 0; e < MSHR_SIZE; ++e) begin : g_fill_mask
        assign fill_mask[e] = fill_fire && (fill_idx == IDX_W'(e));
    end
    wire [MSHR_SIZE-1:0] drain_pend_n = (valid_r & filled_r) | fill_mask;
    wire [2*MSHR_SIZE-1:0] pend_dup = {drain_pend_n, drain_pend_n} >> drain_rr_r;
    wire [MSHR_SIZE-1:0]   pend_rot = pend_dup[MSHR_SIZE-1:0];
    wire             has_drain_n;
    wire [IDX_W-1:0] sel_rot;
    VX_priority_encoder #(
        .N (MSHR_SIZE)
    ) drain_enc (
        .data_in    (pend_rot),
        . onehot_out (),
        .index_out  (sel_rot),
        .valid_out  (has_drain_n)
    );
    wire [IDX_W-1:0] drain_sel_n = sel_rot + drain_rr_r;
    always @(posedge clk) begin
        if (reset || flush) begin
            drain_sel_r <= '0;
            has_drain_r <= 1'b0;
            drain_rr_r  <= '0;
        end else begin
            drain_sel_r <= drain_sel_n;
            has_drain_r <= has_drain_n;
            if (drain_pop) begin
                drain_rr_r <= drain_sel_r + IDX_W'(1);
            end
        end
    end
    wire drain_ne = !q_empty[drain_sel_r];
    wire [POOL_AW-1:0] pool_waddr = {alloc_target, tail_r[alloc_target]};
    wire [PW-1:0] pool_rptr_n = head_r[drain_sel_n] + (q_pop[drain_sel_n] ? PW'(1) : PW'(0));
    wire [POOL_AW-1:0] pool_raddr = {drain_sel_n, pool_rptr_n};
    wire [QDATA_W-1:0] pool_rdata;
    VX_dp_ram #(
        .DATAW    (QDATA_W),
        .SIZE     (POOL_DEPTH),
        .OUT_REG  (1),
        .RDW_MODE ("W")
    ) reqpool (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (alloc_fire),
        .wren  (1'b1),
        .waddr (pool_waddr),
        .wdata (alloc_qdata),
        .raddr (pool_raddr),
        .rdata (pool_rdata)
    );
    wire [PAYLOAD_W-1:0] payload_wdata = {fill_ppn, fill_level, fill_flags};
    wire [PAYLOAD_W-1:0] payload_rdata;
    VX_dp_ram #(
        .DATAW    (PAYLOAD_W),
        .SIZE     (MSHR_SIZE),
        .OUT_REG  (1),
        .RDW_MODE ("W")
    ) payload_store (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (fill_fire),
        .wren  (1'b1),
        .waddr (fill_idx),
        .wdata (payload_wdata),
        .raddr (drain_sel_n),
        .rdata (payload_rdata)
    );
    assign {drain_ppn, drain_level, drain_flags} = payload_rdata;
    assign drain_valid = has_drain_r && drain_ne;
    assign drain_fault = fault_r[drain_sel_r];
    assign drain_qdata = pool_rdata;
    assign drain_pop   = drain_valid && drain_ready;
    for (genvar e = 0; e < MSHR_SIZE; ++e) begin : g_qctrl
        assign q_push[e] = alloc_fire && (alloc_target == IDX_W'(e));
        assign q_pop[e]  = drain_pop && (drain_sel_r == IDX_W'(e));
    end
    wire drain_push = alloc_fire && (alloc_target == drain_sel_r);
    assign drain_free = has_drain_r
        && ((drain_ne && drain_pop && (q_size[drain_sel_r] == SIZE_W'(1)) && !drain_push)
         || (!drain_ne && !drain_push));
    always @(posedge clk) begin
        if (reset || flush) begin
            valid_r  <= '0;
            issued_r <= '0;
            filled_r <= '0;
            fault_r  <= '0;
            amo_r    <= '0;
        end else begin
            if (alloc_fire && !has_match) begin
                valid_r[free_slot]  <= 1'b1;
                issued_r[free_slot] <= 1'b0;
                filled_r[free_slot] <= 1'b0;
                fault_r[free_slot]  <= 1'b0;
                vpn_r[free_slot]    <= alloc_vpn;
                access_r[free_slot] <= alloc_access;
                amo_r[free_slot]    <= alloc_amo;
            end
            if (issue_fire) begin
                issued_r[issue_sel] <= 1'b1;
            end
            if (fill_fire) begin
                filled_r[fill_idx] <= 1'b1;
                fault_r[fill_idx]  <= fill_fault;
            end
            if (drain_free) begin
                valid_r[drain_sel_r]  <= 1'b0;
                filled_r[drain_sel_r] <= 1'b0;
            end
        end
    end
    always @(posedge clk) begin
        if (reset || flush) begin
            for (int e = 0; e < MSHR_SIZE; ++e) begin
                head_r[e]  <= '0;
                tail_r[e]  <= '0;
                count_r[e] <= '0;
            end
        end else begin
            for (int e = 0; e < MSHR_SIZE; ++e) begin
                if (q_push[e]) begin
                    tail_r[e] <= tail_r[e] + PW'(1);
                end
                if (q_pop[e]) begin
                    head_r[e] <= head_r[e] + PW'(1);
                end
                if (q_push[e] && !q_pop[e]) begin
                    count_r[e] <= count_r[e] + SIZE_W'(1);
                end
                if (q_pop[e] && !q_push[e]) begin
                    count_r[e] <= count_r[e] - SIZE_W'(1);
                end
            end
        end
    end
    assign empty = ~(| valid_r);
endmodule
