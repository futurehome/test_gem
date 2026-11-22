module VX_opc_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter NUM_BANKS = 4,
    parameter OUT_BUF   = 3
) (
    input wire              clk,
    input wire              reset,
    VX_writeback_if   writeback_if,
    VX_scoreboard_if  scoreboard_if,
    VX_operands_if   operands_if
);
    localparam REQ_SEL_WIDTH    = SRC_OPD_WIDTH;
    localparam BANK_SEL_BITS    = $clog2(NUM_BANKS);
    localparam BANK_SEL_WIDTH   = (((BANK_SEL_BITS) > 0) ? (BANK_SEL_BITS) : 1);
    localparam BANK_DATA_WIDTH  = 32 * 4;
    localparam BANK_DATA_SIZE   = BANK_DATA_WIDTH / 8;
    localparam BANK_SIZE        = (NUM_REGS * SIMD_COUNT * PER_OPC_WARPS) / NUM_BANKS;
    localparam BANK_ADDR_WIDTH  = $clog2(BANK_SIZE);
    localparam REG_REM_BITS     = NUM_REGS_BITS - BANK_SEL_BITS;
    localparam META_DATAW       = UUID_WIDTH + ISSUE_WIS_W + NCTA_WIDTH + SIMD_IDX_W + 4 + PC_BITS + EX_BITS + INST_OP_BITS + INST_ARGS_BITS + 1 + NUM_XREGS + NUM_REGS_BITS + BYTESEL_BITS + 1 + 1;
    localparam OUT_DATAW        = $bits(operands_t);
    wire [NUM_SRC_OPDS-1:0] src_valid;
    wire [NUM_SRC_OPDS-1:0] req_valid_in, req_ready_in;
    wire [NUM_SRC_OPDS-1:0][REG_REM_BITS-1:0] req_addr_in;
    wire [NUM_SRC_OPDS-1:0][BANK_SEL_WIDTH-1:0] req_bank_idx;
    wire [NUM_BANKS-1:0] gpr_rd_valid, gpr_rd_ready;
    wire [NUM_BANKS-1:0] gpr_rd_valid_st1, gpr_rd_valid_st2;
    wire [NUM_BANKS-1:0][REG_REM_BITS-1:0] gpr_rd_reg, gpr_rd_reg_st1;
    wire [NUM_BANKS-1:0][4-1:0][32-1:0] gpr_rd_data_st2;
    wire [NUM_BANKS-1:0][REQ_SEL_WIDTH-1:0] gpr_rd_opd, gpr_rd_opd_st1, gpr_rd_opd_st2;
    wire [4-1:0] simd_out;
    wire [SIMD_IDX_W-1:0] simd_pid;
    wire simd_sop, simd_eop;
    wire pipe_ready_in;
    wire pipe_valid_st1, pipe_ready_st1;
    wire pipe_valid_st2, pipe_ready_st2;
    wire [META_DATAW-1:0] pipe_mdata, pipe_mdata_st1, pipe_mdata_st2;
    reg [NUM_SRC_OPDS-1:0][(4 * 32)-1:0] opd_buffer_st2, opd_buffer_n_st2;
    reg [NUM_SRC_OPDS-1:0] opd_fetched_st1;
    reg has_collision;
    wire has_collision_st1;
    wire [NUM_SRC_OPDS-1:0][NUM_REGS_BITS-1:0] src_regs;
    assign src_regs = {scoreboard_if.data.rs3, scoreboard_if.data.rs2, scoreboard_if.data.rs1};
    for (genvar i = 0; i < NUM_SRC_OPDS; ++i) begin : g_gpr_rd_reg
        assign req_addr_in[i] = src_regs[i][NUM_REGS_BITS-1 -: REG_REM_BITS];
    end
    for (genvar i = 0; i < NUM_SRC_OPDS; ++i) begin : g_req_bank_idx
        if (NUM_BANKS != 1) begin : g_bn
            assign req_bank_idx[i] = src_regs[i][BANK_SEL_BITS-1:0];
        end else begin : g_b1
            assign req_bank_idx[i] = '0;
        end
    end
    for (genvar i = 0; i < NUM_SRC_OPDS; ++i) begin : g_src_valid
        assign src_valid[i] = scoreboard_if.data.used_rs[i] && (src_regs[i] != 0) && ~opd_fetched_st1[i];
    end
    assign req_valid_in = {NUM_SRC_OPDS{scoreboard_if.valid}} & src_valid;
    VX_stream_xbar #(
        .NUM_INPUTS  (NUM_SRC_OPDS),
        .NUM_OUTPUTS (NUM_BANKS),
        .DATAW       (REG_REM_BITS),
        .ARBITER     ("P"),  
        .OUT_BUF     (0)     
    ) req_xbar (
        .clk       (clk),
        .reset     (reset),
        . collisions (),
        .valid_in  (req_valid_in),
        .data_in   (req_addr_in),
        .sel_in    (req_bank_idx),
        .ready_in  (req_ready_in),
        .valid_out (gpr_rd_valid),
        .data_out  (gpr_rd_reg),
        .sel_out   (gpr_rd_opd),
        .ready_out (gpr_rd_ready)
    );
    assign gpr_rd_ready = {NUM_BANKS{pipe_ready_in}};
    always @(*) begin
        has_collision = 0;
        for (integer i = 0; i < NUM_SRC_OPDS; ++i) begin
            for (integer j = 1; j < (NUM_SRC_OPDS-i); ++j) begin
                has_collision |= src_valid[i]
                              && src_valid[j+i]
                              && (req_bank_idx[i] == req_bank_idx[j+i]);
            end
        end
    end
    wire opd_last_fetch = pipe_ready_in && ~has_collision;
    VX_nz_iterator #(
        .DATAW (4),
        .N     (SIMD_COUNT)
    ) simd_iter (
        .clk     (clk),
        .reset   (reset),
        .valid_in(scoreboard_if.valid),
        .data_in (scoreboard_if.data.tmask),
        .next    (opd_last_fetch),
        . valid_out (),
        .data_out(simd_out),
        .pid     (simd_pid),
        .sop     (simd_sop),
        .eop     (simd_eop)
    );
    assign pipe_mdata = {
        scoreboard_if.data.uuid,
        scoreboard_if.data.wis,
        scoreboard_if.data.cta_id,
        simd_pid,
        simd_out,
        scoreboard_if.data.PC,
        scoreboard_if.data.wb,
        scoreboard_if.data.wr_xregs,
        scoreboard_if.data.ex_type,
        scoreboard_if.data.op_type,
        scoreboard_if.data.op_args,
        scoreboard_if.data.rd,
        scoreboard_if.data.bytesel,
        simd_sop,
        simd_eop
    };
    assign scoreboard_if.ready = opd_last_fetch && simd_eop;
    wire pipe_fire_st1 = pipe_valid_st1 && pipe_ready_st1;
    wire pipe_fire_st2 = pipe_valid_st2 && pipe_ready_st2;
    VX_pipe_buffer #(
        .DATAW  (NUM_BANKS + META_DATAW + 1 + NUM_BANKS * (REG_REM_BITS + REQ_SEL_WIDTH)),
        .RESETW (1)
    ) pipe_reg1 (
        .clk      (clk),
        .reset    (reset),
        .valid_in (scoreboard_if.valid),
        .ready_in (pipe_ready_in),
        .data_in  ({gpr_rd_valid,     pipe_mdata,     has_collision,     gpr_rd_reg,     gpr_rd_opd}),
        .data_out ({gpr_rd_valid_st1, pipe_mdata_st1, has_collision_st1, gpr_rd_reg_st1, gpr_rd_opd_st1}),
        .valid_out(pipe_valid_st1),
        .ready_out(pipe_ready_st1)
    );
    wire [NUM_SRC_OPDS-1:0] req_fire_in = req_valid_in & req_ready_in;
    always @(posedge clk) begin
        if (reset || opd_last_fetch) begin
            opd_fetched_st1 <= '0;
        end else begin
            opd_fetched_st1 <= opd_fetched_st1 | req_fire_in;
        end
    end
    wire pipe_valid2_st1 = pipe_valid_st1 && ~has_collision_st1;
    VX_pipe_buffer #(
        .DATAW  (NUM_BANKS * (1 + REQ_SEL_WIDTH) + META_DATAW),
        .RESETW (1)
    ) pipe_reg2 (
        .clk      (clk),
        .reset    (reset),
        .valid_in (pipe_valid2_st1),
        .ready_in (pipe_ready_st1),
        .data_in  ({gpr_rd_valid_st1, gpr_rd_opd_st1, pipe_mdata_st1}),
        .data_out ({gpr_rd_valid_st2, gpr_rd_opd_st2, pipe_mdata_st2}),
        .valid_out(pipe_valid_st2),
        .ready_out(pipe_ready_st2)
    );
    always @(*) begin
        opd_buffer_n_st2 = opd_buffer_st2;
        for (integer b = 0; b < NUM_BANKS; ++b) begin
            if (gpr_rd_valid_st2[b]) begin
                opd_buffer_n_st2[gpr_rd_opd_st2[b]] = gpr_rd_data_st2[b];
            end
        end
    end
    always @(posedge clk) begin
        if (reset || pipe_fire_st2) begin
            opd_buffer_st2 <= '0;
        end else begin
            opd_buffer_st2 <= opd_buffer_n_st2;
        end
    end
    wire [BANK_ADDR_WIDTH-1:0] gpr_wr_addr;
    if (SIMD_COUNT != 1) begin : g_gpr_wr_addr_sid
        wire [PER_OPC_NW_BITS + REG_REM_BITS-1:0] tmp;
    /*verilator lint_off GENUNNAMED*/  
    if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) == 0) begin 
        assign tmp = writeback_if.data.wis[ISSUE_WIS_W-1 -: PER_OPC_NW_W]; 
    end else if ((PER_OPC_NW_BITS) == 0 && (REG_REM_BITS) != 0) begin 
        assign tmp = writeback_if.data.rd[NUM_REGS_BITS-1 -: REG_REM_BITS]; 
    end else if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) != 0) begin 
        assign tmp = {writeback_if.data.wis[ISSUE_WIS_W-1 -: PER_OPC_NW_W], writeback_if.data.rd[NUM_REGS_BITS-1 -: REG_REM_BITS]}; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
        assign gpr_wr_addr = {writeback_if.data.sid, tmp};
    end else begin : g_gpr_wr_addr
    /*verilator lint_off GENUNNAMED*/  
    if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) == 0) begin 
        assign gpr_wr_addr = writeback_if.data.wis[ISSUE_WIS_W-1 -: PER_OPC_NW_W]; 
    end else if ((PER_OPC_NW_BITS) == 0 && (REG_REM_BITS) != 0) begin 
        assign gpr_wr_addr = writeback_if.data.rd[NUM_REGS_BITS-1 -: REG_REM_BITS]; 
    end else if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) != 0) begin 
        assign gpr_wr_addr = {writeback_if.data.wis[ISSUE_WIS_W-1 -: PER_OPC_NW_W], writeback_if.data.rd[NUM_REGS_BITS-1 -: REG_REM_BITS]}; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
    end
    wire [BANK_SEL_WIDTH-1:0] gpr_wr_bank_idx;
    if (NUM_BANKS != 1) begin : g_gpr_wr_bank_idx_bn
        assign gpr_wr_bank_idx = writeback_if.data.rd[BANK_SEL_BITS-1:0];
    end else begin : g_gpr_wr_bank_idx_b1
        assign gpr_wr_bank_idx = '0;
    end
    wire [BANK_DATA_SIZE-1:0] gpr_wr_byteen;
    for (genvar i = 0; i < 4; ++i) begin : g_gpr_wr_byteen
        assign gpr_wr_byteen[i*XLENB+:XLENB] = writeback_if.data.byteen[i];
    end
    for (genvar b = 0; b < NUM_BANKS; ++b) begin : g_gpr_rams
        wire gpr_wr_enabled;
        if (BANK_SEL_BITS != 0) begin : g_gpr_wr_enabled_bn
            assign gpr_wr_enabled = writeback_if.valid && (gpr_wr_bank_idx == BANK_SEL_BITS'(b));
        end else begin : g_gpr_wr_enabled_b1
            assign gpr_wr_enabled = writeback_if.valid;
        end
        wire [BANK_ADDR_WIDTH-1:0] gpr_rd_addr;
        if (SIMD_COUNT != 1) begin : g_gpr_rd_addr_sid
            wire [PER_OPC_NW_BITS + REG_REM_BITS-1:0] tmp;
    /*verilator lint_off GENUNNAMED*/  
    if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) == 0) begin 
        assign tmp = pipe_mdata_st1[META_DATAW-UUID_WIDTH-1 -: PER_OPC_NW_W]; 
    end else if ((PER_OPC_NW_BITS) == 0 && (REG_REM_BITS) != 0) begin 
        assign tmp = gpr_rd_reg_st1[b]; 
    end else if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) != 0) begin 
        assign tmp = {pipe_mdata_st1[META_DATAW-UUID_WIDTH-1 -: PER_OPC_NW_W], gpr_rd_reg_st1[b]}; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
            assign gpr_rd_addr = {pipe_mdata_st1[META_DATAW-UUID_WIDTH-ISSUE_WIS_W-NCTA_WIDTH-1 -: SIMD_IDX_W], tmp};
        end else begin : g_gpr_rd_addr
    /*verilator lint_off GENUNNAMED*/  
    if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) == 0) begin 
        assign gpr_rd_addr = pipe_mdata_st1[META_DATAW-UUID_WIDTH-1 -: PER_OPC_NW_W]; 
    end else if ((PER_OPC_NW_BITS) == 0 && (REG_REM_BITS) != 0) begin 
        assign gpr_rd_addr = gpr_rd_reg_st1[b]; 
    end else if ((PER_OPC_NW_BITS) != 0 && (REG_REM_BITS) != 0) begin 
        assign gpr_rd_addr = {pipe_mdata_st1[META_DATAW-UUID_WIDTH-1 -: PER_OPC_NW_W], gpr_rd_reg_st1[b]}; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
        end
        VX_dp_ram #(
            .DATAW (BANK_DATA_WIDTH),
            .SIZE  (BANK_SIZE),
            .WRENW (BANK_DATA_SIZE),
            .OUT_REG (1),
            .RDW_MODE ("R")
        ) gpr_ram (
            .clk   (clk),
            .reset (reset),
            .read  (pipe_fire_st1 && gpr_rd_valid_st1[b]),
            .wren  (gpr_wr_byteen),
            .write (gpr_wr_enabled),
            .waddr (gpr_wr_addr),
            .wdata (writeback_if.data.data),
            .raddr (gpr_rd_addr),
            .rdata (gpr_rd_data_st2[b])
        );
    end
    VX_elastic_buffer #(
        .DATAW   (OUT_DATAW),
        .SIZE    ((((OUT_BUF & 7) < (2)) ? (OUT_BUF & 7) : (2))),
        .OUT_REG ((((OUT_BUF & 7) < 2) ? (OUT_BUF & 7) : ((OUT_BUF & 7) - 2)))
    ) out_buf (
        .clk      (clk),
        .reset    (reset),
        .valid_in (pipe_valid_st2),
        .ready_in (pipe_ready_st2),
        .data_in  ({pipe_mdata_st2[META_DATAW-1:2],  
                    opd_buffer_n_st2,  
                    pipe_mdata_st2[1:0]}),  
        .data_out ({
            operands_if.data.uuid,
            operands_if.data.wis,
            operands_if.data.cta_id,
            operands_if.data.sid,
            operands_if.data.tmask,
            operands_if.data.PC,
            operands_if.data.wb,
            operands_if.data.wr_xregs,
            operands_if.data.ex_type,
            operands_if.data.op_type,
            operands_if.data.op_args,
            operands_if.data.rd,
            operands_if.data.bytesel,
            operands_if.data.rs3_data,
            operands_if.data.rs2_data,
            operands_if.data.rs1_data,
            operands_if.data.sop,
            operands_if.data.eop
        }),
        .valid_out(operands_if.valid),
        .ready_out(operands_if.ready)
    );
endmodule
