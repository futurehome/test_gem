module VX_alu_muldiv import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter NUM_LANES = 1
) (
    input wire          clk,
    input wire          reset,
    VX_execute_if execute_if,
    VX_result_if result_if
);
    localparam TAG_WIDTH = $bits(alu_header_t);
    wire [INST_M_BITS-1:0] muldiv_op = INST_M_BITS'(execute_if.data.op_type);
    wire is_mulx_op = inst_m_is_mulx(muldiv_op);
    wire is_signed_op = inst_m_signed(muldiv_op);
    wire is_alu_w = 0;
    wire [NUM_LANES-1:0][32-1:0] mul_result_out;
    alu_header_t mul_hdr_out;
    wire mul_valid_in = execute_if.valid && is_mulx_op;
    wire mul_ready_in;
    wire mul_valid_out;
    wire mul_ready_out;
    wire is_mulh_in      = inst_m_is_mulh(muldiv_op);
    wire is_signed_mul_a = inst_m_signed_a(muldiv_op);
    wire is_signed_mul_b = is_signed_op;
    wire [NUM_LANES-1:0][2*(32+1)-1:0] mul_result_tmp;
    wire is_mulh_out;
    wire is_mul_w_out;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_multiplier
        wire [32:0] mul_in1 = {is_signed_mul_a && execute_if.data.rs1_data[i][32-1], execute_if.data.rs1_data[i]};
        wire [32:0] mul_in2 = {is_signed_mul_b && execute_if.data.rs2_data[i][32-1], execute_if.data.rs2_data[i]};
        wire [11:0][63:0] mul_t;
        for (genvar ai = 0; ai < 4; ++ai) begin : g_mul_a
            for (genvar bi = 0; bi < 3; ++bi) begin : g_mul_b
                localparam integer PP_IDX   = ai * 3 + bi;
                localparam integer PP_SHIFT = 8 * ai + 11 * bi;
                if (ai < 3 && bi < 2) begin : g_uu
                    wire [18:0] mul_pp;
                    VX_multiplier #(
                        .A_WIDTH (8),
                        .B_WIDTH (11),
                        .R_WIDTH (19),
                        .SIGNED  (0),
                        .LATENCY (1)
                    ) mul_pp_inst (
                        .clk    (clk),
                        .enable (mul_ready_in),
                        .dataa  (mul_in1[8*ai +: 8]),
                        .datab  (mul_in2[11*bi +: 11]),
                        .result (mul_pp)
                    );
                    assign mul_t[PP_IDX] = {{45{1'b0}}, mul_pp} << PP_SHIFT;
                end else if (ai < 3) begin : g_us
                    wire [19:0] mul_pp;
                    VX_multiplier #(
                        .A_WIDTH (9),
                        .B_WIDTH (11),
                        .R_WIDTH (20),
                        .SIGNED  (1),
                        .LATENCY (1)
                    ) mul_pp_inst (
                        .clk    (clk),
                        .enable (mul_ready_in),
                        .dataa  ({1'b0, mul_in1[8*ai +: 8]}),
                        .datab  (mul_in2[32:22]),
                        .result (mul_pp)
                    );
                    assign mul_t[PP_IDX] = {{44{mul_pp[19]}}, mul_pp} << PP_SHIFT;
                end else if (bi < 2) begin : g_su
                    wire [20:0] mul_pp;
                    VX_multiplier #(
                        .A_WIDTH (9),
                        .B_WIDTH (12),
                        .R_WIDTH (21),
                        .SIGNED  (1),
                        .LATENCY (1)
                    ) mul_pp_inst (
                        .clk    (clk),
                        .enable (mul_ready_in),
                        .dataa  (mul_in1[32:24]),
                        .datab  ({1'b0, mul_in2[11*bi +: 11]}),
                        .result (mul_pp)
                    );
                    assign mul_t[PP_IDX] = {{43{mul_pp[20]}}, mul_pp} << PP_SHIFT;
                end else begin : g_ss
                    wire [17:0] mul_pp;
                    VX_multiplier #(
                        .A_WIDTH (9),
                        .B_WIDTH (11),
                        .R_WIDTH (18),
                        .SIGNED  (1),
                        .LATENCY (1)
                    ) mul_pp_inst (
                        .clk    (clk),
                        .enable (mul_ready_in),
                        .dataa  (mul_in1[32:24]),
                        .datab  (mul_in2[32:22]),
                        .result (mul_pp)
                    );
                    assign mul_t[PP_IDX] = {{46{1'b0}}, mul_pp} << PP_SHIFT;
                end
            end
        end
        wire [63:0] mul_csa_sum;
        wire [63:0] mul_csa_carry;
        VX_csa_tree #(
            .N  (12),
            .W  (64),
            .K  (1),
            .BAL(1),
            .S  (64)
        ) mul_reduce (
            .operands (mul_t),
            .sum      (mul_csa_sum),
            .carry    (mul_csa_carry)
        );
        wire [63:0] mul_csa_sum_q;
        wire [63:0] mul_csa_carry_q;
        VX_pipe_register #(
            .DATAW (128),
            .DEPTH (1)
        ) mul_reduce_reg (
            .clk      (clk),
            .reset    (1'b0),
            .enable   (mul_ready_in),
            .data_in  ({mul_csa_sum, mul_csa_carry}),
            .data_out ({mul_csa_sum_q, mul_csa_carry_q})
        );
        wire [63:0] mul_prod = mul_csa_sum_q + mul_csa_carry_q;
        VX_pipe_register #(
            .DATAW (66),
            .DEPTH (1)
        ) mul_prod_reg (
            .clk      (clk),
            .reset    (1'b0),
            .enable   (mul_ready_in),
            .data_in  ({2'b0, mul_prod}),
            .data_out (mul_result_tmp[i])
        );
    end
    VX_shift_register #(
        .DATAW  (1 + TAG_WIDTH + 1 + 1),
        .DEPTH  (3),
        .RESETW (1)
    ) mul_shift_reg (
        .clk      (clk),
        .reset    (reset),
        .enable   (mul_ready_in),
        .data_in  ({mul_valid_in,  execute_if.data.header, is_mulh_in,  is_alu_w}),
        .data_out ({mul_valid_out, mul_hdr_out,            is_mulh_out, is_mul_w_out})
    );
    assign mul_ready_in = mul_ready_out || ~mul_valid_out;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_mul_result_out
        assign mul_result_out[i] = is_mulh_out ? mul_result_tmp[i][2*(32)-1:32] : mul_result_tmp[i][32-1:0];
    end
    wire [NUM_LANES-1:0][32-1:0] div_result_out;
    alu_header_t div_hdr_out;
    wire is_rem_op = inst_m_is_rem(muldiv_op);
    wire div_valid_in = execute_if.valid && ~is_mulx_op;
    wire div_ready_in;
    wire div_valid_out;
    wire div_ready_out;
    wire [NUM_LANES-1:0][32-1:0] div_in1;
    wire [NUM_LANES-1:0][32-1:0] div_in2;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_div_in
        assign div_in1[i] = execute_if.data.rs1_data[i];
        assign div_in2[i] = execute_if.data.rs2_data[i];
    end
    wire [NUM_LANES-1:0][32-1:0] div_quotient, div_remainder;
    wire is_rem_op_out;
    wire is_div_w_out;
    wire div_strode;
    wire div_busy;
    VX_elastic_adapter div_elastic_adapter (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (div_valid_in),
        .ready_in  (div_ready_in),
        .valid_out (div_valid_out),
        .ready_out (div_ready_out),
        .strobe    (div_strode),
        .busy      (div_busy)
    );
    VX_serial_div #(
        .WIDTHN (32),
        .WIDTHD (32),
        .WIDTHQ (32),
        .WIDTHR (32),
        .LANES  (NUM_LANES)
    ) serial_div (
        .clk       (clk),
        .reset     (reset),
        .strobe    (div_strode),
        .busy      (div_busy),
        .is_signed (is_signed_op),
        .numer     (div_in1),
        .denom     (div_in2),
        .quotient  (div_quotient),
        .remainder (div_remainder)
    );
    reg [TAG_WIDTH+2-1:0] div_tag_r;
    always @(posedge clk) begin
        if (div_valid_in && div_ready_in) begin
            div_tag_r <= {execute_if.data.header, is_rem_op, is_alu_w};
        end
    end
    assign {div_hdr_out, is_rem_op_out, is_div_w_out} = div_tag_r;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_div_result_out
        assign div_result_out[i] = is_rem_op_out ? div_remainder[i] : div_quotient[i];
    end
    assign execute_if.ready = is_mulx_op ? mul_ready_in : div_ready_in;
    VX_stream_arb #(
        .NUM_INPUTS (2),
        .DATAW (TAG_WIDTH + (NUM_LANES * 32)),
        .ARBITER ("P"),
        .OUT_BUF (2)
    ) rsp_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  ({div_valid_out, mul_valid_out}),
        .ready_in  ({div_ready_out, mul_ready_out}),
        .data_in   ({{div_hdr_out, div_result_out},
                     {mul_hdr_out, mul_result_out}}),
        .data_out  (result_if.data),
        .valid_out (result_if.valid),
        .ready_out (result_if.ready),
        . sel_out ()
    );
endmodule
