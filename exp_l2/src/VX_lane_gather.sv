module VX_lane_gather import VX_gpu_pkg::*; #(
    parameter BLOCK_SIZE = 1,
    parameter NUM_LANES  = 1,
    parameter OUT_BUF    = 0
) (
    input  wire         clk,
    input  wire         reset,
    VX_result_if  result_if [BLOCK_SIZE],
    VX_commit_if commit_if [1]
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
    localparam BLOCK_SIZE_W = (((BLOCK_SIZE) > 1) ? $clog2(BLOCK_SIZE) : 1);
    localparam NUM_PACKETS  = 4 / NUM_LANES;
    localparam LPID_BITS    = $clog2(NUM_PACKETS);
    localparam LPID_WIDTH   = (((LPID_BITS) > 0) ? (LPID_BITS) : 1);
    localparam DATAW        = $bits(pe_result_t);
    localparam DATA_WIS_OFF = DATAW - (UUID_WIDTH + NW_WIDTH);
    wire [BLOCK_SIZE-1:0] result_in_valid;
    wire [BLOCK_SIZE-1:0][DATAW-1:0] result_in_data;
    wire [BLOCK_SIZE-1:0] result_in_ready;
    wire [BLOCK_SIZE-1:0][ISSUE_ISW_W-1:0] result_in_isw;
    for (genvar i = 0; i < BLOCK_SIZE; ++i) begin : g_commit_in
        assign result_in_valid[i] = result_if[i].valid;
        assign result_in_data[i]  = result_if[i].data;
        assign result_if[i].ready = result_in_ready[i];
        if (BLOCK_SIZE != 1) begin : g_result_in_isw_partial
            if (BLOCK_SIZE != 1) begin : g_block
                assign result_in_isw[i] = {result_in_data[i][DATA_WIS_OFF+BLOCK_SIZE_W +: (ISSUE_ISW_W-BLOCK_SIZE_W)], BLOCK_SIZE_W'(i)};
            end else begin : g_no_block
                assign result_in_isw[i] = result_in_data[i][DATA_WIS_OFF +: ISSUE_ISW_W];
            end
        end else begin : g_result_in_isw_full
            assign result_in_isw[i] = BLOCK_SIZE_W'(i);
        end
    end
    reg [1-1:0] result_out_valid;
    reg [1-1:0][DATAW-1:0] result_out_data;
    wire [1-1:0] result_out_ready;
    always @(*) begin
        result_out_valid = '0;
        for (integer i = 0; i < 1; ++i) begin
            result_out_data[i] = 'x;
        end
        for (integer i = 0; i < BLOCK_SIZE; ++i) begin
            result_out_valid[result_in_isw[i]] = result_in_valid[i];
            result_out_data[result_in_isw[i]] = result_in_data[i];
        end
    end
    for (genvar i = 0; i < BLOCK_SIZE; ++i) begin : g_result_in_ready
        assign result_in_ready[i] = result_out_ready[result_in_isw[i]];
    end
    for (genvar i = 0; i < 1; ++i) begin: g_out_bufs
        VX_result_if #(
            .data_t (pe_result_t)
        ) result_tmp_if();
        VX_elastic_buffer #(
            .DATAW   (DATAW),
            .SIZE    ((((OUT_BUF & 7) < (2)) ? (OUT_BUF & 7) : (2))),
            .OUT_REG ((((OUT_BUF & 7) < 2) ? (OUT_BUF & 7) : ((OUT_BUF & 7) - 2)))
        ) out_buf (
            .clk        (clk),
            .reset      (reset),
            .valid_in   (result_out_valid[i]),
            .ready_in   (result_out_ready[i]),
            .data_in    (result_out_data[i]),
            .data_out   (result_tmp_if.data),
            .valid_out  (result_tmp_if.valid),
            .ready_out  (result_tmp_if.ready)
        );
        logic [SIMD_IDX_W-1:0] commit_sid_w;
        logic [4-1:0] commit_tmask_w;
        logic [4-1:0][32-1:0] commit_data_w;
        if (LPID_BITS != 0) begin : g_lpid
            logic [LPID_WIDTH-1:0] lpid;
            if (SIMD_IDX_BITS != 0) begin : g_simd
                assign {commit_sid_w, lpid} = (SIMD_IDX_W+LPID_WIDTH)'(result_tmp_if.data.header.pid);
            end else begin : g_no_simd
                assign commit_sid_w = '0;
                assign lpid = result_tmp_if.data.header.pid;
            end
            always @(*) begin
                commit_tmask_w = '0;
                commit_data_w  = 'x;
                for (integer j = 0; j < NUM_LANES; ++j) begin
                    commit_tmask_w[lpid * NUM_LANES + j] = result_tmp_if.data.header.tmask[j];
                    commit_data_w[lpid * NUM_LANES + j] = result_tmp_if.data.data[j];
                end
            end
        end else begin : g_no_lpid
            assign commit_sid_w   = SIMD_IDX_W'(result_tmp_if.data.header.pid);
            assign commit_tmask_w = result_tmp_if.data.header.tmask;
            assign commit_data_w  = result_tmp_if.data.data;
        end
        assign commit_if[i].valid = result_tmp_if.valid;
        assign commit_if[i].data = {
            result_tmp_if.data.header.uuid,
            result_tmp_if.data.header.wid,
            result_tmp_if.data.header.cta_id,
            commit_sid_w,
            commit_tmask_w,
            result_tmp_if.data.header.PC,
            result_tmp_if.data.header.wb,
            result_tmp_if.data.header.wr_xregs,
            result_tmp_if.data.header.rd,
            result_tmp_if.data.header.bytesel,
            commit_data_w,
            result_tmp_if.data.header.sop,
            result_tmp_if.data.header.eop
        };
        assign result_tmp_if.ready = commit_if[i].ready;
    end
endmodule
