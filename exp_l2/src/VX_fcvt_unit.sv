module VX_fcvt_unit import VX_gpu_pkg::*, VX_fpu_pkg::*;
#(
    parameter LATENCY   = 5,
    parameter FLEN      = 32,
    parameter OUT_REG   = 0,
    parameter SUBNORM_ENABLE = 1,
    parameter EXCEPT_ENABLE  = 1,
    parameter HALF_ENABLE    = 0
) (
    input wire clk,
    input wire reset,
    input wire enable,
    input wire mask,
    input wire [INST_FRM_BITS-1:0] frm,
    input wire is_itof,     
    input wire is_ftoi,     
    input wire is_f2f,      
    input wire is_signed,   
    input wire is_int64,    
    input wire src_fmt,     
    input wire dst_fmt,     
    input wire src_h,
    input wire dst_h,
    input wire [32-1:0]  dataa,
    output wire [32-1:0] result,
    output wire [$bits(VX_fpu_pkg::fflags_t)-1:0] fflags
);
    localparam F32_EXP  = 8,  F32_MAN = 23, F32_BIAS = 127;
    localparam F64_EXP  = 11, F64_MAN = 52, F64_BIAS = 1023;
    localparam F16_EXP  = 5,  F16_MAN = 10, F16_BIAS = 15;
    localparam HAS_D    = (FLEN >= 64);
    localparam HAS_H    = (HALF_ENABLE != 0);
    localparam SUPER_MAN = HAS_D ? F64_MAN : F32_MAN;
    localparam SUPER_EXP = HAS_D ? F64_EXP : F32_EXP;
    localparam S_MAN_WIDTH      = (((1 + SUPER_MAN) > (32)) ? (1 + SUPER_MAN) : (32));
    localparam S_EXP_WIDTH      = ((($clog2(32)) > (SUPER_EXP + 2)) ? ($clog2(32)) : (SUPER_EXP + 2)) + 2;
    localparam LZC_RESULT_WIDTH = $clog2(S_MAN_WIDTH);
    wire src_is_h = HAS_H & src_h;
    wire dst_is_h = HAS_H & dst_h;
    wire src_is_d = HAS_D & src_fmt & ~src_is_h;
    wire dst_is_d = HAS_D & dst_fmt & ~dst_is_h;
    wire f2f      = (HAS_D | HAS_H) & is_f2f;
    reg [LATENCY-1:0] mask_pipe;
    always @(posedge clk) begin
        if (reset) begin
            mask_pipe <= '0;
        end else if (enable) begin
            mask_pipe <= {mask_pipe[LATENCY-2:0], mask};
        end
    end
    localparam STG2_CYC = LATENCY - 5;
    wire stg2_mask = (STG2_CYC == 0) ? mask : mask_pipe[STG2_CYC-1];
    wire [63:0] safe_dataa = 64'(dataa);
    wire [15:0] h_op = (&dataa[32-1:16]) ? dataa[15:0] : 16'h7E00;
    wire [31:0] s_op;
    if (HAS_D) begin : g_s_unbox
        assign s_op = (&dataa[32-1:32]) ? dataa[31:0] : 32'h7FC00000;
    end else begin : g_s_raw
        assign s_op = dataa[31:0];
    end
    wire               input_fp_sgn = src_is_h ? h_op[15] : src_is_d ? safe_dataa[63] : s_op[31];
    fclass_t fclass32;
    VX_fp_classifier #(
        .EXP_BITS (F32_EXP),
        .MAN_BITS (F32_MAN)
    ) fp_classifier32 (
        .exp_i  (s_op[F32_MAN +: F32_EXP]),
        .man_i  (s_op[F32_MAN-1:0]),
        .clss_o (fclass32)
    );
    fclass_t fclass_sd;
    if (HAS_D) begin : g_classify_d
        fclass_t fclass64;
        VX_fp_classifier #(
            .EXP_BITS (F64_EXP),
            .MAN_BITS (F64_MAN)
        ) fp_classifier64 (
            .exp_i  (safe_dataa[F64_MAN +: F64_EXP]),
            .man_i  (safe_dataa[F64_MAN-1:0]),
            .clss_o (fclass64)
        );
        assign fclass_sd = src_is_d ? fclass64 : fclass32;
    end else begin : g_classify_s
        assign fclass_sd = fclass32;
    end
    fclass_t fclass;
    if (HAS_H) begin : g_classify_h
        fclass_t fclass16;
        VX_fp_classifier #(
            .EXP_BITS (F16_EXP),
            .MAN_BITS (F16_MAN)
        ) fp_classifier16 (
            .exp_i  (h_op[F16_MAN +: F16_EXP]),
            .man_i  (h_op[F16_MAN-1:0]),
            .clss_o (fclass16)
        );
        assign fclass = src_is_h ? fclass16 : fclass_sd;
    end else begin : g_classify_no_h
        assign fclass = fclass_sd;
    end
    wire src_daz = (SUBNORM_ENABLE == 0) & fclass.is_subnormal;
    wire [S_MAN_WIDTH-1:0] fp_unpacked_mant = src_daz ? '0
        : src_is_h ? S_MAN_WIDTH'({fclass.is_normal, h_op[F16_MAN-1:0]})
        : src_is_d ? S_MAN_WIDTH'({fclass.is_normal, safe_dataa[F64_MAN-1:0]})
                   : S_MAN_WIDTH'({fclass.is_normal, s_op[F32_MAN-1:0]});
    wire signed [S_EXP_WIDTH-1:0] src_bias_s = src_is_h ? S_EXP_WIDTH'(F16_BIAS)
                                             : src_is_d ? S_EXP_WIDTH'(F64_BIAS) : S_EXP_WIDTH'(F32_BIAS);
    wire [SUPER_EXP-1:0] src_exp_sd;
    if (HAS_D) begin : g_srcexp_d
        assign src_exp_sd = src_is_d ? safe_dataa[F64_MAN +: F64_EXP]
                                     : SUPER_EXP'(s_op[F32_MAN +: F32_EXP]);
    end else begin : g_srcexp_s
        assign src_exp_sd = s_op[F32_MAN +: F32_EXP];
    end
    wire [SUPER_EXP-1:0] src_exp_raw = src_is_h ? SUPER_EXP'(h_op[F16_MAN +: F16_EXP]) : src_exp_sd;
    wire i_sign = safe_dataa[is_int64 ? (32-1) : 31] && is_signed;
    wire [32-1:0] i_mag_raw = i_sign ? (-dataa) : dataa;
    wire [32-1:0] i_mag = is_int64 ? i_mag_raw : 32'(i_mag_raw[31:0]);
    logic [S_MAN_WIDTH-1:0]        unpacked_mant_s0;
    logic signed [S_EXP_WIDTH-1:0] unpacked_exp_s0;
    wire input_sign_s0 = is_itof ? i_sign : input_fp_sgn;
    always_comb begin
        if (is_itof) begin
            unpacked_mant_s0 = S_MAN_WIDTH'(i_mag);
            unpacked_exp_s0  = S_EXP_WIDTH'(32 - 1);
        end else begin  
            unpacked_mant_s0 = fp_unpacked_mant;
            unpacked_exp_s0  = S_EXP_WIDTH'(src_exp_raw) - src_bias_s
                             + S_EXP_WIDTH'({1'b0, fclass.is_subnormal});
        end
    end
    wire is_itof_s1, is_ftoi_s1, is_f2f_s1, is_signed_s1, is_int64_s1, input_sign_s1, src_d_s1, dst_d_s1, src_h_s1, dst_h_s1;
    wire [INST_FRM_BITS-1:0] frm_s1;
    fclass_t fclass_s1;
    wire [S_MAN_WIDTH-1:0]        unpacked_mant_s1;
    wire signed [S_EXP_WIDTH-1:0] unpacked_exp_s1;
    VX_pipe_register #(
        .DATAW (10 + INST_FRM_BITS + $bits(fclass_t) + S_MAN_WIDTH + S_EXP_WIDTH),
        .DEPTH (LATENCY > 5)
    ) pipe_reg1 (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && mask),
        .data_in  ({is_itof,    is_ftoi,    f2f,       is_signed,    is_int64,    src_is_d, dst_is_d, src_is_h, dst_is_h, input_sign_s0, frm,    fclass,    unpacked_mant_s0, unpacked_exp_s0}),
        .data_out ({is_itof_s1, is_ftoi_s1, is_f2f_s1, is_signed_s1, is_int64_s1, src_d_s1, dst_d_s1, src_h_s1, dst_h_s1, input_sign_s1, frm_s1, fclass_s1, unpacked_mant_s1, unpacked_exp_s1})
    );
    wire [LZC_RESULT_WIDTH-1:0] renorm_shamt_s1;
    wire mant_is_nonzero_s1;
    wire [S_MAN_WIDTH-1:0] lzc_in_s1;
    wire                   lzc_neg_s1;
    wire                   lzc_lowmask_s1;
    if (LATENCY > 5) begin : g_lzc_mag
        assign lzc_in_s1      = unpacked_mant_s1;
        assign lzc_neg_s1     = 1'b0;
        assign lzc_lowmask_s1 = 1'b0;
    end else begin : g_lzc_inv
        wire [32-1:0] i_inv_raw = dataa ^ {32{i_sign}};
        wire [32-1:0] i_inv     = is_int64 ? i_inv_raw : 32'(i_inv_raw[31:0]);
        assign lzc_in_s1      = is_itof ? S_MAN_WIDTH'(i_inv) : fp_unpacked_mant;
        assign lzc_neg_s1     = is_itof && i_sign;
        assign lzc_lowmask_s1 = ~(| ((i_inv >> 1) & ~i_inv));
    end
    wire [LZC_RESULT_WIDTH-1:0] lzc_raw_s1;
    wire                        lzc_valid_s1;
    VX_lzc #(
        .N (S_MAN_WIDTH)
    ) lzc (
        .data_in   (lzc_in_s1),
        .data_out  (lzc_raw_s1),
        .valid_out (lzc_valid_s1)
    );
    assign renorm_shamt_s1    = ~lzc_neg_s1   ? lzc_raw_s1
                              : ~lzc_valid_s1 ? LZC_RESULT_WIDTH'(S_MAN_WIDTH - 1)
                                              : (lzc_raw_s1 - LZC_RESULT_WIDTH'(lzc_lowmask_s1));
    assign mant_is_nonzero_s1 = lzc_valid_s1 || lzc_neg_s1;
    wire mant_is_zero_s1 = ~mant_is_nonzero_s1;
    wire is_itof_s2, is_ftoi_s2, is_f2f_s2, is_signed_s2, is_int64_s2, input_sign_s2, mant_is_zero_s2, src_d_s2, dst_d_s2, src_h_s2, dst_h_s2;
    wire [INST_FRM_BITS-1:0] frm_s2;
    fclass_t fclass_s2;
    wire [S_MAN_WIDTH-1:0]        unpacked_mant_s2;
    wire signed [S_EXP_WIDTH-1:0] unpacked_exp_s2;
    wire [LZC_RESULT_WIDTH-1:0]   renorm_shamt_s2;
    VX_pipe_register #(
        .DATAW (11 + INST_FRM_BITS + $bits(fclass_t) + S_MAN_WIDTH + S_EXP_WIDTH + LZC_RESULT_WIDTH),
        .DEPTH (LATENCY > 4)
    ) pipe_reg2 (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && stg2_mask),
        .data_in  ({is_itof_s1, is_ftoi_s1, is_f2f_s1, is_signed_s1, is_int64_s1, input_sign_s1, mant_is_zero_s1, src_d_s1, dst_d_s1, src_h_s1, dst_h_s1, frm_s1, fclass_s1, unpacked_mant_s1, unpacked_exp_s1, renorm_shamt_s1}),
        .data_out ({is_itof_s2, is_ftoi_s2, is_f2f_s2, is_signed_s2, is_int64_s2, input_sign_s2, mant_is_zero_s2, src_d_s2, dst_d_s2, src_h_s2, dst_h_s2, frm_s2, fclass_s2, unpacked_mant_s2, unpacked_exp_s2, renorm_shamt_s2})
    );
    wire [S_EXP_WIDTH-1:0] fp_mant_offset_s2 = S_EXP_WIDTH'(S_MAN_WIDTH - 1)
        - (src_h_s2 ? S_EXP_WIDTH'(F16_MAN) : src_d_s2 ? S_EXP_WIDTH'(F64_MAN) : S_EXP_WIDTH'(F32_MAN));
    wire [S_MAN_WIDTH-1:0]        norm_mant_s2 = unpacked_mant_s2 << renorm_shamt_s2;
    wire signed [S_EXP_WIDTH-1:0] norm_exp_s2  = unpacked_exp_s2 - S_EXP_WIDTH'({1'b0, renorm_shamt_s2})
        + (is_itof_s2 ? S_EXP_WIDTH'(0) : fp_mant_offset_s2);
    wire is_itof_s3, is_ftoi_s3, is_f2f_s3, is_signed_s3, is_int64_s3, input_sign_s3, mant_is_zero_s3, src_d_s3, dst_d_s3, dst_h_s3;
    wire [INST_FRM_BITS-1:0] frm_s3;
    fclass_t fclass_s3;
    wire [S_MAN_WIDTH-1:0]        norm_mant_s3;
    wire signed [S_EXP_WIDTH-1:0] norm_exp_s3;
    wire signed [S_EXP_WIDTH-1:0] unpacked_exp_s3;  
    VX_pipe_register #(
        .DATAW (10 + INST_FRM_BITS + $bits(fclass_t) + S_MAN_WIDTH + 2*S_EXP_WIDTH),
        .DEPTH (LATENCY > 3)
    ) pipe_reg3 (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && mask_pipe[LATENCY-5]),
        .data_in  ({is_itof_s2, is_ftoi_s2, is_f2f_s2, is_signed_s2, is_int64_s2, input_sign_s2, mant_is_zero_s2, src_d_s2, dst_d_s2, dst_h_s2, frm_s2, fclass_s2, norm_mant_s2, norm_exp_s2,  unpacked_exp_s2}),
        .data_out ({is_itof_s3, is_ftoi_s3, is_f2f_s3, is_signed_s3, is_int64_s3, input_sign_s3, mant_is_zero_s3, src_d_s3, dst_d_s3, dst_h_s3, frm_s3, fclass_s3, norm_mant_s3, norm_exp_s3,  unpacked_exp_s3})
    );
    wire signed [S_EXP_WIDTH-1:0] f2i_shamt_s3 = S_EXP_WIDTH'(S_MAN_WIDTH - 1) - unpacked_exp_s3;
    wire signed [S_EXP_WIDTH-1:0] dst_bias_s3 = dst_h_s3 ? S_EXP_WIDTH'(F16_BIAS)
                                              : dst_d_s3 ? S_EXP_WIDTH'(F64_BIAS) : S_EXP_WIDTH'(F32_BIAS);
    wire signed [S_EXP_WIDTH-1:0] dst_exp_s3  = norm_exp_s3 + dst_bias_s3;
    wire signed [S_EXP_WIDTH-1:0] dst_inf_exp_s3 = dst_h_s3 ? S_EXP_WIDTH'(31) : S_EXP_WIDTH'(255);
    wire f2f_narrow_s3 = is_f2f_s3 & ~dst_d_s3 & ~fclass_s3.is_nan & ~fclass_s3.is_inf & ~fclass_s3.is_zero;
    wire f2f_uf_s3     = f2f_narrow_s3 & (dst_exp_s3 <= 0);                   
    wire f2f_of_s3     = f2f_narrow_s3 & (dst_exp_s3 >= dst_inf_exp_s3);      
    wire f2f_tiny0_s3  = f2f_narrow_s3 & (dst_exp_s3 == 0);
    wire signed [S_EXP_WIDTH-1:0] denorm_sh_s3 = S_EXP_WIDTH'(1) - dst_exp_s3;  
    logic [S_EXP_WIDTH-1:0] align_shamt_s3;
    always_comb begin
        if (is_ftoi_s3) begin  
            align_shamt_s3 = (f2i_shamt_s3 > S_EXP_WIDTH'(S_MAN_WIDTH + 1)) ? S_EXP_WIDTH'(S_MAN_WIDTH + 1) :
                             (f2i_shamt_s3 < 0) ? '0 : f2i_shamt_s3;
        end else if (f2f_uf_s3) begin  
            align_shamt_s3 = (denorm_sh_s3 > S_EXP_WIDTH'(S_MAN_WIDTH + 1)) ? S_EXP_WIDTH'(S_MAN_WIDTH + 1) : denorm_sh_s3;
        end else begin  
            align_shamt_s3 = '0;
        end
    end
    wire [SUPER_EXP-1:0] final_exp_s3 = SUPER_EXP'(dst_exp_s3);
    wire is_itof_s4, is_ftoi_s4, is_f2f_s4, is_signed_s4, is_int64_s4, input_sign_s4, mant_is_zero_s4, src_d_s4, dst_d_s4, dst_h_s4;
    wire f2f_uf_s4, f2f_of_s4, f2f_tiny0_s4;
    wire [INST_FRM_BITS-1:0] frm_s4;
    fclass_t fclass_s4;
    wire [S_MAN_WIDTH-1:0]  norm_mant_s4;
    wire [S_EXP_WIDTH-1:0]  align_shamt_s4;
    wire [SUPER_EXP-1:0]    final_exp_s4;
    wire signed [S_EXP_WIDTH-1:0] unpacked_exp_s4;  
    VX_pipe_register #(
        .DATAW (13 + INST_FRM_BITS + $bits(fclass_t) + S_MAN_WIDTH + S_EXP_WIDTH + SUPER_EXP + S_EXP_WIDTH),
        .DEPTH (LATENCY > 2)
    ) pipe_reg4 (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && mask_pipe[LATENCY-4]),
        .data_in  ({is_itof_s3, is_ftoi_s3, is_f2f_s3, is_signed_s3, is_int64_s3, input_sign_s3, mant_is_zero_s3, src_d_s3, dst_d_s3, dst_h_s3, f2f_uf_s3, f2f_of_s3, f2f_tiny0_s3, frm_s3, fclass_s3, norm_mant_s3, align_shamt_s3, final_exp_s3, unpacked_exp_s3}),
        .data_out ({is_itof_s4, is_ftoi_s4, is_f2f_s4, is_signed_s4, is_int64_s4, input_sign_s4, mant_is_zero_s4, src_d_s4, dst_d_s4, dst_h_s4, f2f_uf_s4, f2f_of_s4, f2f_tiny0_s4, frm_s4, fclass_s4, norm_mant_s4, align_shamt_s4, final_exp_s4, unpacked_exp_s4})
    );
    wire [2*S_MAN_WIDTH:0] aligned_mant_full_s4 = {norm_mant_s4, {(S_MAN_WIDTH+1){1'b0}}} >> align_shamt_s4;
    wire [S_MAN_WIDTH-1:0] aligned_mant_s4 = aligned_mant_full_s4[2*S_MAN_WIDTH : S_MAN_WIDTH+1];
    wire                   guard_bit_s4    = aligned_mant_full_s4[S_MAN_WIDTH];
    wire                   round_bit_s4    = aligned_mant_full_s4[S_MAN_WIDTH-1];
    wire                   sticky_bit_s4   = |aligned_mant_full_s4[S_MAN_WIDTH-2:0];
    wire [5:0] dst_man_w_s4 = dst_h_s4 ? 6'(F16_MAN) : dst_d_s4 ? 6'(F64_MAN) : 6'(F32_MAN);
    wire [6:0] fp_trunc_sh_s4 = 7'(S_MAN_WIDTH - 1) - 7'(dst_man_w_s4);
    wire [S_MAN_WIDTH-1:0] fp_trunc_s4      = aligned_mant_s4 >> fp_trunc_sh_s4;
    wire                   fp_guard_s4      = aligned_mant_s4[LZC_RESULT_WIDTH'(fp_trunc_sh_s4 - 7'd1)];
    wire [S_MAN_WIDTH-1:0] fp_sticky_mask_s4= (S_MAN_WIDTH'(1) << (fp_trunc_sh_s4 - 7'd1)) - 1;
    wire                   sticky_red_s4    = |(aligned_mant_s4 & fp_sticky_mask_s4) | guard_bit_s4 | round_bit_s4 | sticky_bit_s4;
    wire [S_MAN_WIDTH-1:0] fine_trunc_s4    = norm_mant_s4 >> fp_trunc_sh_s4;
    wire [S_MAN_WIDTH-1:0] fine_ones_s4     = (S_MAN_WIDTH'(1) << (dst_man_w_s4 + 6'd1)) - 1;
    wire [2:0]             fine_round_s4    = {fine_trunc_s4 == fine_ones_s4,
                                               norm_mant_s4[LZC_RESULT_WIDTH'(fp_trunc_sh_s4 - 7'd1)],
                                               |(norm_mant_s4 & fp_sticky_mask_s4)};
    logic [1:0]            round_sticky_bits_s4;
    logic [S_MAN_WIDTH-1:0] pre_round_abs_s4;
    always_comb begin
        if (is_ftoi_s4) begin  
            round_sticky_bits_s4 = {guard_bit_s4, round_bit_s4 | sticky_bit_s4};
            pre_round_abs_s4     = aligned_mant_s4;
        end else begin  
            round_sticky_bits_s4 = {fp_guard_s4, sticky_red_s4};
            pre_round_abs_s4     = fp_trunc_s4;
        end
    end
    wire is_itof_s5, is_ftoi_s5, is_f2f_s5, is_signed_s5, is_int64_s5, input_sign_s5, mant_is_zero_s5, src_d_s5, dst_d_s5, dst_h_s5;
    wire f2f_uf_s5, f2f_of_s5, f2f_tiny0_s5;
    wire [2:0] fine_round_s5;
    wire [INST_FRM_BITS-1:0] frm_s5;
    fclass_t fclass_s5;
    wire [1:0]            round_sticky_bits_s5;
    wire [S_MAN_WIDTH-1:0] pre_round_abs_s5;
    wire [SUPER_EXP-1:0]  final_exp_s5;
    wire signed [S_EXP_WIDTH-1:0] unpacked_exp_s5;
    VX_pipe_register #(
        .DATAW (16 + INST_FRM_BITS + $bits(fclass_t) + 2 + S_MAN_WIDTH + SUPER_EXP + S_EXP_WIDTH),
        .DEPTH (LATENCY > 1)
    ) pipe_reg5 (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && mask_pipe[LATENCY-3]),
        .data_in  ({is_itof_s4, is_ftoi_s4, is_f2f_s4, is_signed_s4, is_int64_s4, input_sign_s4, mant_is_zero_s4, src_d_s4, dst_d_s4, dst_h_s4, f2f_uf_s4, f2f_of_s4, f2f_tiny0_s4, fine_round_s4, frm_s4, fclass_s4, round_sticky_bits_s4, pre_round_abs_s4, final_exp_s4, unpacked_exp_s4}),
        .data_out ({is_itof_s5, is_ftoi_s5, is_f2f_s5, is_signed_s5, is_int64_s5, input_sign_s5, mant_is_zero_s5, src_d_s5, dst_d_s5, dst_h_s5, f2f_uf_s5, f2f_of_s5, f2f_tiny0_s5, fine_round_s5, frm_s5, fclass_s5, round_sticky_bits_s5, pre_round_abs_s5, final_exp_s5, unpacked_exp_s5})
    );
    wire [S_MAN_WIDTH-1:0] rounded_abs_s5;
    wire rounded_sign_s5;
    VX_fp_rounding #(
        .DAT_WIDTH (S_MAN_WIDTH)
    ) fp_rounding (
        .abs_value_i         (pre_round_abs_s5),
        .sign_i              (input_sign_s5),
        .round_sticky_bits_i (round_sticky_bits_s5),
        .rnd_mode_i          (frm_s5),
        .effective_subtraction_i (1'b0),
        .abs_rounded_o       (rounded_abs_s5),
        .sign_o              (rounded_sign_s5),
        . exact_zero_o ()
    );
    wire [63:0] safe_rounded_abs = 64'(rounded_abs_s5);
    wire [15:0] final_exp_16     = 16'(final_exp_s5);
    wire [15:0] safe_dst_exp     = (mant_is_zero_s5 | f2f_uf_s5) ? 16'h0 : final_exp_16;
    wire [63:0] abs_xlen_64  = 64'(rounded_abs_s5[32-1:0]);
    wire [63:0] safe_int_res = rounded_sign_s5 ? (-abs_xlen_64) : abs_xlen_64;
    wire [31:0] int_32_res   = safe_int_res[31:0];
    wire [63:0] int_64_res   = safe_int_res;
    wire f32_man_ovf = f2f_uf_s5 ? rounded_abs_s5[F32_MAN] : rounded_abs_s5[F32_MAN + 1];
    wire [F32_EXP-1:0] fp32_exp = safe_dst_exp[F32_EXP-1:0] + F32_EXP'(f32_man_ovf);
    wire [F32_MAN-1:0] fp32_man = f32_man_ovf ? '0 : safe_rounded_abs[F32_MAN-1:0];
    wire [31:0] fp_32_res = {rounded_sign_s5, fp32_exp, fp32_man};
    wire [32-1:0] f32_boxed = (32 > 32) ? {{(32-32){1'b1}}, fp_32_res}
                                                            : 32'(fp_32_res);
    wire [32-1:0] fp_dst_res;
    wire f2f_nv_s5, f2f_nx_s5, f2f_of_out_s5, f2f_uf_out_s5;
    if (HAS_D || HAS_H) begin : g_fp_pack_f2f
        wire [32-1:0] fp64_boxed;
        if (HAS_D) begin : g_fp64
            wire f64_man_ovf = rounded_abs_s5[F64_MAN + 1];
            wire [F64_EXP-1:0] fp64_exp = safe_dst_exp[F64_EXP-1:0] + F64_EXP'(f64_man_ovf);
            wire [F64_MAN-1:0] fp64_man = f64_man_ovf ? '0 : safe_rounded_abs[F64_MAN-1:0];
            assign fp64_boxed = 32'({rounded_sign_s5, fp64_exp, fp64_man});
        end else begin : g_no_fp64
            assign fp64_boxed = '0;
        end
        wire f16_man_ovf = f2f_uf_s5 ? rounded_abs_s5[F16_MAN] : rounded_abs_s5[F16_MAN + 1];
        wire [F16_EXP-1:0] fp16_exp = safe_dst_exp[F16_EXP-1:0] + F16_EXP'(f16_man_ovf);
        wire [F16_MAN-1:0] fp16_man = f16_man_ovf ? '0 : safe_rounded_abs[F16_MAN-1:0];
        wire [15:0] fp_16_res = {rounded_sign_s5, fp16_exp, fp16_man};
        wire [32-1:0] qnan_d = 32'(64'h7FF8000000000000);
        wire [32-1:0] inf_d  = 32'({input_sign_s5, 11'h7FF, 52'd0});
        wire [32-1:0] zero_d = 32'({input_sign_s5, 63'd0});
        wire [31:0] qnan_s32 = 32'h7FC00000;
        wire [31:0] inf_s32  = {input_sign_s5, 8'hFF, 23'd0};
        wire [31:0] zero_s32 = {input_sign_s5, 31'd0};
        wire [31:0] max_s32  = {input_sign_s5, 8'hFE, {23{1'b1}}};
        wire [15:0] qnan_h16 = 16'h7E00;
        wire [15:0] inf_h16  = {input_sign_s5, 5'h1F, 10'd0};
        wire [15:0] zero_h16 = {input_sign_s5, 15'd0};
        wire [15:0] max_h16  = {input_sign_s5, 5'h1E, {10{1'b1}}};
        wire [32-1:0] box_s_qnan = (32 > 32) ? {{(32-32){1'b1}}, qnan_s32} : 32'(qnan_s32);
        wire [32-1:0] box_s_inf  = (32 > 32) ? {{(32-32){1'b1}}, inf_s32}  : 32'(inf_s32);
        wire [32-1:0] box_s_zero = (32 > 32) ? {{(32-32){1'b1}}, zero_s32} : 32'(zero_s32);
        wire [32-1:0] box_s_max  = (32 > 32) ? {{(32-32){1'b1}}, max_s32}  : 32'(max_s32);
        wire [32-1:0] box_h_res  = {{(32-16){1'b1}}, fp_16_res};
        wire [32-1:0] box_h_qnan = {{(32-16){1'b1}}, qnan_h16};
        wire [32-1:0] box_h_inf  = {{(32-16){1'b1}}, inf_h16};
        wire [32-1:0] box_h_zero = {{(32-16){1'b1}}, zero_h16};
        wire [32-1:0] box_h_max  = {{(32-16){1'b1}}, max_h16};
        wire [32-1:0] normal_dst = dst_d_s5 ? fp64_boxed : dst_h_s5 ? box_h_res : f32_boxed;
        wire is_nan_src  = is_f2f_s5 & fclass_s5.is_nan;
        wire is_inf_src  = is_f2f_s5 & fclass_s5.is_inf;
        wire is_zero_src = is_f2f_s5 & fclass_s5.is_zero;
        wire is_fin_src  = is_f2f_s5 & ~fclass_s5.is_nan & ~fclass_s5.is_inf & ~fclass_s5.is_zero;
        wire of_to_inf = (frm_s5 == INST_FRM_RNE) || (frm_s5 == INST_FRM_RMM)
                      || ((frm_s5 == INST_FRM_RUP) && ~input_sign_s5)
                      || ((frm_s5 == INST_FRM_RDN) &&  input_sign_s5);
        wire of_post   = is_fin_src & ~dst_d_s5 & ~f2f_of_s5
                       & (dst_h_s5 ? (fp16_exp == 5'h1F) : (fp32_exp == 8'hFF));
        wire [1:0] fine_rounded;
        VX_fp_rounding #(
            .DAT_WIDTH (2)
        ) fine_rounding (
            .abs_value_i         (2'b01),
            .sign_i              (input_sign_s5),
            .round_sticky_bits_i (fine_round_s5[1:0]),
            .rnd_mode_i          (frm_s5),
            .effective_subtraction_i (1'b0),
            .abs_rounded_o       (fine_rounded),
            . sign_o (),
            . exact_zero_o ()
        );
        wire not_tiny = f2f_tiny0_s5 & fine_round_s5[2] & fine_rounded[1];
        reg [32-1:0] dst_r;
        always_comb begin
            if (is_nan_src) begin
                dst_r = dst_d_s5 ? qnan_d : dst_h_s5 ? box_h_qnan : box_s_qnan;
            end else if (is_inf_src) begin
                dst_r = dst_d_s5 ? inf_d : dst_h_s5 ? box_h_inf : box_s_inf;
            end else if (is_zero_src) begin
                dst_r = dst_d_s5 ? zero_d : dst_h_s5 ? box_h_zero : box_s_zero;
            end else if (f2f_of_s5) begin
                dst_r = dst_h_s5 ? (of_to_inf ? box_h_inf : box_h_max)
                                 : (of_to_inf ? box_s_inf : box_s_max);
            end else begin
                dst_r = normal_dst;
            end
        end
        assign fp_dst_res    = dst_r;
        assign f2f_nv_s5     = is_f2f_s5 & fclass_s5.is_signaling;
        assign f2f_of_out_s5 = f2f_of_s5 | of_post;
        assign f2f_uf_out_s5 = f2f_uf_s5 & ~not_tiny;
        assign f2f_nx_s5     = is_fin_src & ((|round_sticky_bits_s5) | f2f_of_out_s5);
    end else begin : g_fp_pack_s
        assign fp_dst_res    = f32_boxed;
        assign f2f_nv_s5     = 1'b0;
        assign f2f_nx_s5     = 1'b0;
        assign f2f_of_out_s5 = 1'b0;
        assign f2f_uf_out_s5 = 1'b0;
    end
    wire use_neg_sat_s5 = fclass_s5.is_inf && input_sign_s5;
    wire [31:0] nan_inf_32 = use_neg_sat_s5 ? (is_signed_s5 ? 32'h80000000 : 32'h00000000)
                                             : (is_signed_s5 ? 32'h7FFFFFFF : 32'hFFFFFFFF);
    wire [63:0] nan_inf_64 = use_neg_sat_s5 ? (is_signed_s5 ? 64'h8000000000000000 : 64'h0000000000000000)
                                             : (is_signed_s5 ? 64'h7FFFFFFFFFFFFFFF : 64'hFFFFFFFFFFFFFFFF);
    wire f2i_s32_pos_ovf = is_signed_s5 && !is_int64_s5 && !input_sign_s5 && (|rounded_abs_s5[S_MAN_WIDTH-1:31]);
    wire f2i_s32_neg_ovf = is_signed_s5 && !is_int64_s5 &&  input_sign_s5 && (rounded_abs_s5 > S_MAN_WIDTH'(32'h80000000));
    wire f2i_u32_neg_ovf = !is_signed_s5 && !is_int64_s5 && rounded_sign_s5 && (|rounded_abs_s5);
    wire round_carry_out_s5 = (rounded_abs_s5 == '0) && (|pre_round_abs_s5);
    wire f2i_u32_pos_ovf = !is_signed_s5 && !is_int64_s5 && !input_sign_s5
                         && ((unpacked_exp_s5 >= S_EXP_WIDTH'(32)) || round_carry_out_s5);
    wire f2i_u64_pos_ovf;
    if (32 == 64) begin : g_f2i_u64pos
        assign f2i_u64_pos_ovf = !is_signed_s5 && is_int64_s5 && !input_sign_s5
                               && ((unpacked_exp_s5 >= S_EXP_WIDTH'(64)) || round_carry_out_s5);
    end else begin : g_f2i_no_u64pos
        assign f2i_u64_pos_ovf = 1'b0;
    end
    wire f2i_s64_pos_ovf, f2i_s64_neg_ovf, f2i_u64_neg_ovf;
    if (32 == 64) begin : g_f2i_64ovf
        assign f2i_s64_pos_ovf = is_signed_s5 && is_int64_s5 && !input_sign_s5 && (|rounded_abs_s5[S_MAN_WIDTH-1:63]);
        assign f2i_s64_neg_ovf = is_signed_s5 && is_int64_s5 &&  input_sign_s5 && (rounded_abs_s5 > S_MAN_WIDTH'(64'h8000000000000000));
        assign f2i_u64_neg_ovf = !is_signed_s5 && is_int64_s5 && rounded_sign_s5 && (|rounded_abs_s5);
    end else begin : g_f2i_no64ovf
        assign f2i_s64_pos_ovf = 1'b0;
        assign f2i_s64_neg_ovf = 1'b0;
        assign f2i_u64_neg_ovf = 1'b0;
    end
    logic [63:0] res_val_64;
    logic [31:0] res_val_32;
    fflags_t final_fflags_s5;
    always_comb begin
        final_fflags_s5 = '0;
        res_val_64 = '0;
        res_val_32 = '0;
        if (is_ftoi_s5) begin
            if (fclass_s5.is_nan || fclass_s5.is_inf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = is_int64_s5 ? nan_inf_64 : {{32{nan_inf_32[31]}}, nan_inf_32};
                res_val_32 = nan_inf_32;
            end else if (f2i_s32_pos_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = {32'h00000000, 32'h7FFFFFFF};
                res_val_32 = 32'h7FFFFFFF;
            end else if (f2i_s32_neg_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = {{32{1'b1}}, 32'h80000000};
                res_val_32 = 32'h80000000;
            end else if (f2i_u32_neg_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = '0;
                res_val_32 = '0;
            end else if (f2i_u32_pos_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = {32'h00000000, 32'hFFFFFFFF};
                res_val_32 = 32'hFFFFFFFF;
            end else if (f2i_u64_pos_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = 64'hFFFFFFFFFFFFFFFF;
                res_val_32 = 32'hFFFFFFFF;
            end else if (f2i_s64_pos_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = 64'h7FFFFFFFFFFFFFFF;
                res_val_32 = 32'h7FFFFFFF;
            end else if (f2i_s64_neg_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = 64'h8000000000000000;
                res_val_32 = 32'h80000000;
            end else if (f2i_u64_neg_ovf) begin
                final_fflags_s5.NV = 1'b1;
                res_val_64 = '0;
                res_val_32 = '0;
            end else begin
                res_val_64 = is_int64_s5 ? int_64_res : {{32{int_32_res[31]}}, int_32_res};
                res_val_32 = int_32_res;
                final_fflags_s5.NX = (|round_sticky_bits_s5);
            end
        end else begin
            res_val_64 = 64'(fp_dst_res);
            res_val_32 = fp_dst_res[31:0];
            final_fflags_s5.NV = f2f_nv_s5;
            final_fflags_s5.OF = f2f_of_out_s5;
            final_fflags_s5.UF = f2f_uf_out_s5 & (|round_sticky_bits_s5);
            final_fflags_s5.NX = is_f2f_s5 ? f2f_nx_s5 : (|round_sticky_bits_s5);
        end
    end
    wire [32-1:0] final_result_s5;
    if (32 == 64) begin : g_out_x64
        assign final_result_s5 = res_val_64;
    end else begin : g_out_x32
        assign final_result_s5 = res_val_32;
    end
    fflags_t out_fflags_s5;
    assign out_fflags_s5 = EXCEPT_ENABLE ? final_fflags_s5 : '0;
    VX_pipe_register #(
        .DATAW (32 + $bits(VX_fpu_pkg::fflags_t)),
        .DEPTH (OUT_REG)
    ) pipe_reg_out (
        .clk      (clk),
        .reset    (reset),
        .enable   (enable && mask_pipe[LATENCY-2]),
        .data_in  ({final_result_s5, out_fflags_s5}),
        .data_out ({result,          fflags})
    );
endmodule
