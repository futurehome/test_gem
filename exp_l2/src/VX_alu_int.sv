module VX_alu_int import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter BLOCK_IDX = 0,
    parameter NUM_LANES = 1
) (
    input wire              clk,
    input wire              reset,
    VX_execute_if     execute_if,
    VX_result_if     result_if,
    VX_branch_ctl_if branch_ctl_if
);
    localparam LANE_BITS      = $clog2(NUM_LANES);
    localparam LANE_WIDTH     = (((LANE_BITS) > 0) ? (LANE_BITS) : 1);
    localparam SHIFT_IMM_BITS = $clog2(32);
    wire [NUM_LANES-1:0][32-1:0] add_result;
    wire [NUM_LANES-1:0][32:0]   sub_result;  
    reg  [NUM_LANES-1:0][32-1:0] shr_zic_result;
    reg  [NUM_LANES-1:0][32-1:0] msc_result;
    wire [NUM_LANES-1:0][32-1:0] add_result_w;
    wire [NUM_LANES-1:0][32-1:0] sub_result_w;
    wire [NUM_LANES-1:0][32-1:0] shr_result_w;
    reg  [NUM_LANES-1:0][32-1:0] msc_result_w;
    reg  [NUM_LANES-1:0][32-1:0] vote_result;
    wire  [NUM_LANES-1:0][32-1:0] shfl_result;
    reg [NUM_LANES-1:0][32-1:0] alu_result;
    wire [NUM_LANES-1:0][32-1:0] alu_result_r;
    wire is_alu_w = 0;
    wire [INST_ALU_BITS-1:0] alu_op = INST_ALU_BITS'(execute_if.data.op_type);
    wire [INST_BR_BITS-1:0]   br_op = INST_BR_BITS'(execute_if.data.op_type);
    wire                   is_br_op = (execute_if.data.op_args.alu.xtype == ALU_TYPE_BRANCH);
    wire                  is_alu_op = (execute_if.data.op_args.alu.xtype == ALU_TYPE_ARITH);
    wire                  is_sub_op = inst_alu_is_sub(alu_op);
    wire                  is_signed = inst_alu_signed(alu_op);
    wire [1:0]             op_class = is_br_op ? inst_br_class(alu_op) : inst_alu_class(alu_op);
    wire [NUM_LANES-1:0][32-1:0] alu_in1 = execute_if.data.rs1_data;
    wire [NUM_LANES-1:0][32-1:0] alu_in2 = execute_if.data.rs2_data;
    wire [1:0] wg_src_offset = execute_if.data.op_args.alu.imm20[1:0];  
    wire is_br_jal_op = is_br_op && (br_op <= INST_BR_JAL);
    wire is_lui_op = is_alu_op && (alu_op == INST_ALU_LUI || alu_op == INST_ALU_AUIPC);
    wire [31:0] lui_imm32 = {execute_if.data.op_args.alu.imm20, 12'd0};
    wire [20:0] br_imm21 = {execute_if.data.op_args.alu.imm20, 1'b0};
    wire [32-1:0] alu_imm = {{(32-$bits(execute_if.data.op_args.alu.imm20)+1){execute_if.data.op_args.alu.imm20[$bits(execute_if.data.op_args.alu.imm20)-1]}}, execute_if.data.op_args.alu.imm20[$bits(execute_if.data.op_args.alu.imm20)-2:0]};
    wire [32-1:0] lui_imm = {{(32-$bits(lui_imm32)+1){lui_imm32[$bits(lui_imm32)-1]}}, lui_imm32[$bits(lui_imm32)-2:0]};
    wire [32-1:0] br_imm  = {{(32-$bits(br_imm21)+1){br_imm21[$bits(br_imm21)-1]}}, br_imm21[$bits(br_imm21)-2:0]};
    wire [32-1:0] add_imm = is_lui_op ? lui_imm : (is_br_jal_op ? br_imm : alu_imm);
    wire [NUM_LANES-1:0][32-1:0] add_in1_PC  = execute_if.data.op_args.alu.use_PC ? {NUM_LANES{to_fullPC(execute_if.data.header.PC)}} : alu_in1;
    wire [NUM_LANES-1:0][32-1:0] add_in2_imm = execute_if.data.op_args.alu.use_imm ? {NUM_LANES{add_imm}} : alu_in2;
    wire [NUM_LANES-1:0][32-1:0] sub_in2_imm = (execute_if.data.op_args.alu.use_imm && ~is_br_op) ? {NUM_LANES{alu_imm}} : alu_in2;
    wire [NUM_LANES-1:0][32-1:0] alu_in2_imm = execute_if.data.op_args.alu.use_imm ? {NUM_LANES{alu_imm}} : alu_in2;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_add_result
        assign add_result[i] = add_in1_PC[i] + add_in2_imm[i];
        assign add_result_w[i] = 32'($signed(alu_in1[i][31:0] + alu_in2_imm[i][31:0]));
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_sub_result
        wire [32:0] sub_in1 = {is_signed & alu_in1[i][32-1], alu_in1[i]};
        wire [32:0] sub_in2 = {is_signed & sub_in2_imm[i][32-1], sub_in2_imm[i]};
        assign sub_result[i]   = sub_in1 - sub_in2;
        assign sub_result_w[i] = 32'($signed(alu_in1[i][31:0] - alu_in2_imm[i][31:0]));
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_shr_result
        wire [32:0] shr_in1 = {is_signed && alu_in1[i][32-1], alu_in1[i]};
        always @(*) begin
            case (alu_op[1:0])
                2'b10, 2'b11: begin  
                    shr_zic_result[i] = alu_in1[i] & {32{alu_op[0] ^ (| alu_in2[i])}};
                end
                default: begin  
                    shr_zic_result[i] = 32'($signed(shr_in1) >>> alu_in2_imm[i][SHIFT_IMM_BITS-1:0]);
                end
            endcase
        end
        wire [32:0] shr_in1_w = {is_signed && alu_in1[i][31], alu_in1[i][31:0]};
        wire [31:0] shr_res_w = 32'($signed(shr_in1_w) >>> alu_in2_imm[i][4:0]);
        assign shr_result_w[i] = 32'($signed(shr_res_w));
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_msc_result
        always @(*) begin
            case (alu_op[1:0])
                2'b00: msc_result[i] = alu_in1[i] & alu_in2_imm[i];  
                2'b01: msc_result[i] = alu_in1[i] | alu_in2_imm[i];  
                2'b10: msc_result[i] = alu_in1[i] ^ alu_in2_imm[i];  
                2'b11: msc_result[i] = alu_in1[i] << alu_in2_imm[i][SHIFT_IMM_BITS-1:0];  
            endcase
        end
        assign msc_result_w[i] = 32'($signed(alu_in1[i][31:0] << alu_in2_imm[i][4:0]));  
    end
    wire [NUM_LANES-1:0] vote_true, vote_false;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_vote_calc
        wire pred = alu_in1[i][0];
        assign vote_true[i]  = execute_if.data.header.tmask[i] && pred;
        assign vote_false[i] = execute_if.data.header.tmask[i] && ~pred;
    end
    wire has_vote_true  = (| vote_true);
    wire has_vote_false = (| vote_false);
    wire vote_all  = ~has_vote_false;
    wire vote_any  = has_vote_true;
    wire vote_none = ~has_vote_true;
    wire vote_uni  = vote_all || vote_none;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_vote_result
        always @(*) begin
            case (alu_op[1:0])
                INST_VOTE_ALL: vote_result[i] = 32'(vote_all);
                INST_VOTE_ANY: vote_result[i] = 32'(vote_any);
                INST_VOTE_UNI: vote_result[i] = 32'(vote_uni);
                INST_VOTE_BAL: vote_result[i] = 32'(vote_true);
            endcase
        end
    end
    wire [LANE_WIDTH-1:0] last_tid, last_tid_r;
    wire [NUM_LANES-1:0][32-1:0] wgather_result;
    if (NUM_LANES > 1) begin : g_wgather
        wire [NUM_LANES-1:0][32-1:0] alu_in3 = execute_if.data.rs3_data;
        for (genvar i = 0; i < NUM_LANES; ++i) begin : g_i
            wire [LANE_BITS-1:0] nominal  = (LANE_BITS'(i) & ~LANE_BITS'(3)) | LANE_BITS'(wg_src_offset);
            wire [LANE_BITS-1:0] src_lane = execute_if.data.header.tmask[nominal] ? nominal : last_tid;
            wire [1:0]           offset   = 2'(i) - wg_src_offset;  
            assign wgather_result[i] = (offset == 2'd1) ? alu_in1[src_lane]
                                     : (offset == 2'd2) ? alu_in2[src_lane]
                                     : (offset == 2'd3) ? alu_in3[src_lane]
                                     : 32'(0);  
        end
    end else begin : g_wgather_0
        assign wgather_result[0] = alu_in1[0];
    end
    if (NUM_LANES > 1) begin : g_shfl
        for (genvar i = 0; i < NUM_LANES; ++i) begin : g_i
            wire [LANE_BITS-1:0] bval = alu_in2[i][0 +: LANE_BITS];
            wire [LANE_BITS-1:0] cval = alu_in2[i][6 +: LANE_BITS];
            wire [LANE_BITS-1:0] mask = alu_in2[i][12 +: LANE_BITS];
            wire [LANE_BITS-1:0] minLane = (LANE_BITS'(i) & mask);
            wire [LANE_BITS-1:0] maxLane = minLane | (cval & ~(mask));
            wire [LANE_BITS:0]   lane_up   = LANE_BITS'(i) - bval;
            wire [LANE_BITS:0]   lane_down = LANE_BITS'(i) + bval;
            wire [LANE_BITS-1:0] lane_bfly = LANE_BITS'(i) ^ bval;
            wire [LANE_BITS-1:0] lane_idx  = minLane | (bval & ~mask);
            reg [LANE_BITS-1:0] lane;
            always @(*) begin
                lane = LANE_BITS'(i);
                case (alu_op[1:0])
                    INST_SHFL_UP: begin
                        if ($signed(lane_up) >= $signed({1'b0, minLane})) begin
                            lane = lane_up[LANE_BITS-1:0];
                        end
                    end
                    INST_SHFL_DOWN: begin
                        if (lane_down <= {1'b0, maxLane}) begin
                            lane = lane_down[LANE_BITS-1:0];
                        end
                    end
                    INST_SHFL_BFLY: begin
                        if (lane_bfly <= maxLane) begin
                            lane = lane_bfly;
                        end
                    end
                    INST_SHFL_IDX: begin
                        if (lane_idx <= maxLane) begin
                            lane = lane_idx;
                        end
                    end
                endcase
            end
            assign shfl_result[i] = execute_if.data.header.tmask[lane] ? alu_in1[lane] : alu_in1[i];
        end
    end else begin : g_shfl_0
        assign shfl_result[0] = alu_in1[0];
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_alu_result
        wire [32-1:0] slt_br_result = 32'({is_br_op && ~(| sub_result[i][32-1:0]), sub_result[i][32]});
        wire [32-1:0] sub_slt_br_result = (is_sub_op && ~is_br_op) ? sub_result[i][32-1:0] : slt_br_result;
        always @(*) begin
            if (execute_if.data.op_args.alu.xtype == ALU_TYPE_OTHER) begin
                case (alu_op[3:2])
                    2'b00: alu_result[i] = vote_result[i];
                    2'b01: alu_result[i] = shfl_result[i];
                    2'b10: alu_result[i] = wgather_result[i];
                    default: alu_result[i] = vote_result[i];
                endcase
            end else begin
                case ({is_alu_w, op_class})
                    3'b000: alu_result[i] = add_result[i];       
                    3'b001: alu_result[i] = sub_slt_br_result;   
                    3'b010: alu_result[i] = shr_zic_result[i];   
                    3'b011: alu_result[i] = msc_result[i];       
                    3'b100: alu_result[i] = add_result_w[i];     
                    3'b101: alu_result[i] = sub_result_w[i];     
                    3'b110: alu_result[i] = shr_result_w[i];     
                    3'b111: alu_result[i] = msc_result_w[i];     
                endcase
            end
        end
    end
    wire [INST_BR_BITS-1:0] br_op_r;
    wire [PC_BITS-1:0] cbr_dest, cbr_dest_r;
    wire is_br_op_r;
    assign cbr_dest = from_fullPC(add_result[0]);
    if (LANE_BITS != 0) begin : g_last_tid
        VX_priority_encoder #(
            .N (NUM_LANES),
            .REVERSE (1)
        ) last_tid_sel (
            .data_in (execute_if.data.header.tmask),
            .index_out (last_tid),
            . onehot_out (),
            . valid_out ()
        );
    end else begin : g_tid_0
        assign last_tid = 0;
    end
    wire [NUM_LANES-1:0] wg_src_mask;
    for (genvar k = 0; k < NUM_LANES; ++k) begin : g_wg_src_mask
        assign wg_src_mask[k] = (2'(k) == wg_src_offset);
    end
    alu_header_t alu_hdr_in;
    always @(*) begin
        alu_hdr_in = execute_if.data.header;
        if ((execute_if.data.op_args.alu.xtype == ALU_TYPE_OTHER) && alu_op[3]) begin
            alu_hdr_in.tmask = ~wg_src_mask;
        end
    end
    VX_elastic_buffer #(
        .DATAW ($bits(alu_header_t) + (NUM_LANES * 32) + PC_BITS + 1 + INST_BR_BITS + LANE_WIDTH + 0)
    ) rsp_buf (
        .clk      (clk),
        .reset    (reset),
        .valid_in (execute_if.valid),
        .ready_in (execute_if.ready),
        .data_in  ({alu_hdr_in,           alu_result,   cbr_dest,   is_br_op,   br_op,   last_tid
                 }),
        .data_out ({result_if.data.header, alu_result_r, cbr_dest_r, is_br_op_r, br_op_r, last_tid_r
                 }),
        .valid_out (result_if.valid),
        .ready_out (result_if.ready)
    );
    wire is_br_neg  = inst_br_is_neg(br_op_r);
    wire is_br_less = inst_br_is_less(br_op_r);
    wire is_br_static = inst_br_is_static(br_op_r);
    wire is_trap_entry = is_br_op_r && (br_op_r == INST_BR_ECALL || br_op_r == INST_BR_EBREAK);
    wire is_mret_op    = is_br_op_r && (br_op_r == INST_BR_MRET || br_op_r == INST_BR_SRET || br_op_r == INST_BR_URET);
    wire [3:0] br_trap_cause = (br_op_r == INST_BR_EBREAK) ? 4'd3 : 4'd11;  
    wire [32-1:0] br_result = alu_result_r[last_tid_r];
    wire is_less  = br_result[0];
    wire is_equal = br_result[1];
    wire result_fire = result_if.valid && result_if.ready;
    wire br_enable = result_fire && is_br_op_r && result_if.data.header.eop;
    wire br_taken = ((is_br_less ? is_less : is_equal) ^ is_br_neg) | is_br_static;
    wire [PC_BITS-1:0] br_dest = is_trap_entry ? result_if.data.header.PC
                               : is_br_static  ? from_fullPC(br_result)
                               : cbr_dest_r;
    wire [NW_WIDTH-1:0] br_wid;
    /*verilator lint_off GENUNNAMED*/  
    if (1 != 1) begin 
        if (1 != 4) begin 
            assign br_wid = {result_if.data.header.wid[NW_WIDTH-1:$clog2(1)], $clog2(1)'(BLOCK_IDX)}; 
        end else begin 
            assign br_wid = NW_WIDTH'(BLOCK_IDX); 
        end 
    end else begin 
        assign br_wid = result_if.data.header.wid; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
    VX_pipe_register #(
        .DATAW  (1 + NW_WIDTH + 1 + PC_BITS + 1 + 1 + 4),
        .RESETW (1)
    ) branch_reg (
        .clk      (clk),
        .reset    (reset),
        .enable   (1'b1),
        .data_in  ({br_enable,           br_wid,            br_taken,            br_dest,            is_trap_entry,         is_mret_op,            br_trap_cause}),
        .data_out ({branch_ctl_if.valid, branch_ctl_if.wid, branch_ctl_if.taken, branch_ctl_if.dest, branch_ctl_if.is_trap, branch_ctl_if.is_mret, branch_ctl_if.trap_cause})
    );
    wire [PC_BITS-1:0] current_pc = result_if.data.header.PC;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_result
        wire [32-1:0] PC_next = to_fullPC(current_pc) + 32'(4);
        assign result_if.data.data[i] = (is_br_op_r && is_br_static) ? PC_next : alu_result_r[i];
    end
endmodule
