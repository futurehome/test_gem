module VX_lane_dispatch import VX_gpu_pkg::*; #(
    parameter BLOCK_SIZE = 1,
    parameter NUM_LANES  = 1,
    parameter OUT_BUF    = 0,
    parameter MAX_FANOUT = 8
) (
    input  wire             clk,
    input  wire             reset,
    VX_dispatch_if    dispatch_if [1],
    VX_execute_if    execute_if [BLOCK_SIZE]
);
    typedef struct packed { 
        logic [UUID_WIDTH-1:0]           uuid; 
        logic [NW_WIDTH-1:0]             wid; 
        logic [NCTA_WIDTH-1:0]           cta_id; 
        logic [NUM_LANES-1:0]            tmask; 
        logic [(((4 / NUM_LANES) > 1) ? $clog2(4 / NUM_LANES) : 1)-1:0] pid; 
        logic                            sop; 
        logic                            eop; 
        logic [PC_BITS-1:0]              PC; 
        logic                            wb; 
        logic [NUM_XREGS-1:0]            wr_xregs; 
        logic [NUM_REGS_BITS-1:0]        rd; 
        logic [BYTESEL_BITS-1:0]         bytesel; 
    } pe_header_t; 
    typedef struct packed { 
        pe_header_t              header; 
        logic [INST_OP_BITS-1:0]         op_type; 
        op_args_t                        op_args; 
        logic [NUM_LANES-1:0][32-1:0] rs1_data; 
        logic [NUM_LANES-1:0][32-1:0] rs2_data; 
        logic [NUM_LANES-1:0][32-1:0] rs3_data; 
    } pe_execute_t; 
    typedef struct packed { 
        pe_header_t              header; 
        logic [NUM_LANES-1:0][32-1:0] data; 
    } pe_result_t;
    localparam IN_DATAW     = $bits(dispatch_t);
    localparam OUT_DATAW    = $bits(pe_execute_t);
    localparam BLOCK_SIZE_W = (((BLOCK_SIZE) > 1) ? $clog2(BLOCK_SIZE) : 1);
    localparam NUM_PACKETS  = 4 / NUM_LANES;
    localparam LPID_BITS    = $clog2(NUM_PACKETS);
    localparam LPID_WIDTH   = (((LPID_BITS) > 0) ? (LPID_BITS) : 1);
    localparam GPID_BITS    = $clog2(4 / NUM_LANES);
    localparam GPID_WIDTH   = (((GPID_BITS) > 0) ? (GPID_BITS) : 1);
    localparam BATCH_COUNT  = 1 / BLOCK_SIZE;
    localparam BATCH_COUNT_W= (((BATCH_COUNT) > 1) ? $clog2(BATCH_COUNT) : 1);
    localparam ISSUE_W      = (((1) > 1) ? $clog2(1) : 1);
    localparam FANOUT_ENABLE= (4 > (MAX_FANOUT + MAX_FANOUT /2));
    localparam DATA_IN_TMASK_OFF = IN_DATAW - (UUID_WIDTH + ISSUE_WIS_W + NCTA_WIDTH + SIMD_IDX_W + 4);
    localparam DATA_IN_OPDS_OFF = 1 + 1;
    typedef struct packed {
        logic [2:0][NUM_LANES-1:0][32-1:0] rsdata;
        logic [NUM_LANES-1:0] tmask;
    } packet_t;
    wire [1-1:0] dispatch_valid;
    wire [1-1:0][IN_DATAW-1:0] dispatch_data;
    wire [1-1:0] dispatch_ready;
    for (genvar i = 0; i < 1; ++i) begin : g_dispatch_data
        assign dispatch_valid[i] = dispatch_if[i].valid;
        assign dispatch_data[i] = dispatch_if[i].data;
        assign dispatch_if[i].ready = dispatch_ready[i];
    end
    wire [BLOCK_SIZE-1:0] block_valid;
    wire [BLOCK_SIZE-1:0] block_ready;
    wire [BLOCK_SIZE-1:0][NUM_LANES-1:0] block_tmask;
    wire [BLOCK_SIZE-1:0][2:0][NUM_LANES-1:0][32-1:0] block_rsdata;
    wire [BLOCK_SIZE-1:0][LPID_WIDTH-1:0] block_pid;
    wire [BLOCK_SIZE-1:0] block_sop;
    wire [BLOCK_SIZE-1:0] block_eop;
    wire [BLOCK_SIZE-1:0] block_done;
    wire batch_done = (& block_done);
    logic [BATCH_COUNT_W-1:0] batch_idx;
    if (BATCH_COUNT != 1) begin : g_batch_idx
        wire [BATCH_COUNT_W-1:0] batch_idx_n;
        wire [BATCH_COUNT-1:0] valid_batches;
        for (genvar i = 0; i < BATCH_COUNT; ++i) begin : g_valid_batches
            assign valid_batches[i] = | dispatch_valid[i * BLOCK_SIZE +: BLOCK_SIZE];
        end
        VX_generic_arbiter #(
            .NUM_REQS    (BATCH_COUNT),
            .TYPE        ("P")
        ) batch_sel (
            .clk          (clk),
            .reset        (reset),
            .requests     (valid_batches),
            .grant_index  (batch_idx_n),
            . grant_onehot (),
            . grant_valid (),
            .grant_ready  (batch_done)
        );
        always @(posedge clk) begin
            if (reset) begin
                batch_idx <= '0;
            end else if (batch_done) begin
                batch_idx <= batch_idx_n;
            end
        end
    end else begin : g_batch_idx_0
        assign batch_idx = 0;
    end
    wire [BLOCK_SIZE-1:0][ISSUE_W-1:0] issue_indices;
    for (genvar block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin : g_issue_indices
        assign issue_indices[block_idx] = ISSUE_W'(batch_idx * BLOCK_SIZE) + ISSUE_W'(block_idx);
    end
    for (genvar block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin : g_blocks
        wire [ISSUE_W-1:0] issue_idx = issue_indices[block_idx];
        wire [ISSUE_WIS_W-1:0] dispatch_wis    = dispatch_data[issue_idx][DATA_IN_TMASK_OFF + 4 + SIMD_IDX_W + NCTA_WIDTH +: ISSUE_WIS_W];
        wire [NCTA_WIDTH-1:0]  dispatch_cta_id = dispatch_data[issue_idx][DATA_IN_TMASK_OFF + 4 + SIMD_IDX_W +: NCTA_WIDTH];
        wire [SIMD_IDX_W-1:0]  dispatch_sid    = dispatch_data[issue_idx][DATA_IN_TMASK_OFF + 4 +: SIMD_IDX_W];
        wire dispatch_sop = dispatch_data[issue_idx][1];
        wire dispatch_eop = dispatch_data[issue_idx][0];
        wire [4-1:0] dispatch_tmask;
        wire [2:0][4-1:0][32-1:0] dispatch_rsdata;
        assign dispatch_tmask = dispatch_data[issue_idx][DATA_IN_TMASK_OFF +: 4];
        assign dispatch_rsdata[0] = dispatch_data[issue_idx][DATA_IN_OPDS_OFF + 2 * 4 * 32 +: 4 * 32];
        assign dispatch_rsdata[1] = dispatch_data[issue_idx][DATA_IN_OPDS_OFF + 1 * 4 * 32 +: 4 * 32];
        assign dispatch_rsdata[2] = dispatch_data[issue_idx][DATA_IN_OPDS_OFF + 0 * 4 * 32 +: 4 * 32];
        wire valid_p, ready_p;
        if (4 != NUM_LANES) begin : g_partial_simd
            packet_t [NUM_PACKETS-1:0] packets;
            for (genvar i = 0; i < NUM_PACKETS; ++i) begin : g_per_packet_data
                for (genvar j = 0; j < NUM_LANES; ++j) begin : g_j
                    localparam k = i * NUM_LANES + j;
                    assign packets[i].tmask[j]   = dispatch_tmask[k];
                    assign packets[i].rsdata[0][j] = dispatch_rsdata[0][k];
                    assign packets[i].rsdata[1][j] = dispatch_rsdata[1][k];
                    assign packets[i].rsdata[2][j] = dispatch_rsdata[2][k];
                end
            end
            wire [LPID_WIDTH-1:0] start_p;
            wire is_first_p, is_last_p;
            packet_t block_packet;
            wire fire_p = valid_p && ready_p;
            VX_nz_iterator #(
                .DATAW   ($bits(packet_t)),
                .KEYW    (NUM_LANES),
                .N       (NUM_PACKETS),
                .OUT_REG (FANOUT_ENABLE)
            ) packet_iter (
                .clk     (clk),
                .reset   (reset),
                .valid_in(dispatch_valid[issue_idx]),
                .data_in (packets),
                .next    (fire_p),
                .valid_out(valid_p),
                .data_out(block_packet),
                .pid     (start_p),
                .sop     (is_first_p),
                .eop     (is_last_p)
            );
            assign block_tmask[block_idx] = block_packet.tmask;
            assign block_rsdata[block_idx] = block_packet.rsdata;
            assign block_pid[block_idx]   = start_p;
            assign block_sop[block_idx]   = is_first_p;
            assign block_eop[block_idx]   = is_last_p;
            assign block_valid[block_idx] = valid_p;
            assign block_ready[block_idx] = ready_p;
            assign block_done[block_idx]  = (fire_p && is_last_p) || ~dispatch_valid[issue_idx];
        end else begin : g_full_simd
            assign valid_p = dispatch_valid[issue_idx];
            assign block_tmask[block_idx] = dispatch_tmask;
            assign block_rsdata[block_idx] = dispatch_rsdata;
            assign block_pid[block_idx]   = 0;
            assign block_sop[block_idx]   = 1;
            assign block_eop[block_idx]   = 1;
            assign block_valid[block_idx] = valid_p;
            assign block_ready[block_idx] = ready_p;
            assign block_done[block_idx]  = ready_p || ~valid_p;
        end
        wire [ISSUE_ISW_W-1:0] isw;
        if (BATCH_COUNT != 1) begin : g_isw_batch
            if (BLOCK_SIZE != 1) begin : g_block
                assign isw = {batch_idx, BLOCK_SIZE_W'(block_idx)};
            end else begin : g_no_block
                assign isw = batch_idx;
            end
        end else begin : g_isw
            assign isw = block_idx;
        end
        wire [NW_WIDTH-1:0] block_wid = wis_to_wid(dispatch_wis, isw);
        wire [GPID_WIDTH-1:0] warp_pid = GPID_WIDTH'(block_pid[block_idx]) + GPID_WIDTH'(dispatch_sid * NUM_PACKETS);
        wire warp_sop = block_sop[block_idx] && dispatch_sop;
        wire warp_eop = block_eop[block_idx] && dispatch_eop;
        VX_elastic_buffer #(
            .DATAW   (OUT_DATAW),
            .SIZE    ((((OUT_BUF & 7) < (2)) ? (OUT_BUF & 7) : (2))),
            .OUT_REG ((((OUT_BUF & 7) < 2) ? (OUT_BUF & 7) : ((OUT_BUF & 7) - 2)))
        ) buf_out (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (valid_p),
            .ready_in  (ready_p),
            .data_in   ({
                dispatch_data[issue_idx][IN_DATAW-1 -: UUID_WIDTH],
                block_wid,
                dispatch_cta_id,
                block_tmask[block_idx],
                warp_pid,
                warp_sop,
                warp_eop,
                dispatch_data[issue_idx][DATA_IN_TMASK_OFF-1 : (DATA_IN_OPDS_OFF + NUM_SRC_OPDS * 4 * 32)],
                block_rsdata[block_idx][0],
                block_rsdata[block_idx][1],
                block_rsdata[block_idx][2]
            }),
            .data_out  (execute_if[block_idx].data),
            .valid_out (execute_if[block_idx].valid),
            .ready_out (execute_if[block_idx].ready)
        );
    end
    reg [1-1:0] ready_in;
    always @(*) begin
        ready_in = 0;
        for (integer block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin
            ready_in[issue_indices[block_idx]] = block_valid[block_idx] && block_ready[block_idx] && block_eop[block_idx];
        end
    end
    assign dispatch_ready = ready_in;
endmodule
