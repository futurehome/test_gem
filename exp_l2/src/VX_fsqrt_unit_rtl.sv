module VX_fsqrt_unit_rtl import VX_gpu_pkg::*, VX_fpu_pkg::*; #(
    parameter LATENCY = 17,
    parameter FLEN    = 32,
    parameter USE_DSP = 0,
    parameter SUBNORM_ENABLE = 1,
    parameter EXCEPT_ENABLE = 1
) (
    input  wire clk,
    input  wire reset,
    input  wire enable,
    input  wire mask,
    input  wire [INST_FMT_BITS-1:0] fmt,
    input  wire [INST_FRM_BITS-1:0] frm,
    input  wire [FLEN-1:0] dataa,    
    output wire [FLEN-1:0] result,
    output wire [$bits(VX_fpu_pkg::fflags_t)-1:0] fflags
);
    localparam HAS_D     = (FLEN >= 64);
    wire is_d = HAS_D ? fmt[0] : 1'b0;
    localparam SUPER_MAN = HAS_D ? 52 : 23;
    localparam SUPER_SIG = SUPER_MAN + 1;                  
    localparam PRE_LATENCY  = 1;
    localparam INI_LATENCY  = 1;
    localparam CONV_LATENCY = 1;
    localparam NRM_LATENCY  = 1;
    localparam SCALE_W    = 5;                              
    localparam SCALE_SQRT = (SUPER_SIG % 2 == 1) ? 5 : 4;  
    localparam W_BITS   = SUPER_SIG + SCALE_W + 1;         
    localparam CS_BITS  = W_BITS + 1;                      
    localparam NR_BITS  = (SUPER_SIG + 2) + ((SUPER_SIG + 2) % 2);  
    localparam NR_STAGES = NR_BITS / 2;                   
    localparam EXP_W    = HAS_D ? 14 : 10;                
    localparam SQRT_LEAD = SUPER_SIG + SCALE_SQRT - 1;    
    reg [LATENCY-1:0] mask_pipe;
    always @(posedge clk) begin
        if (reset) begin
            mask_pipe <= '0;
        end else if (enable) begin
            mask_pipe <= {mask_pipe[LATENCY-2:0], mask};
        end
    end
    wire valid_ini  = mask_pipe[PRE_LATENCY-1];
    wire valid_conv = mask_pipe[PRE_LATENCY+INI_LATENCY+NR_STAGES-1];
    wire valid_nrm  = mask_pipe[PRE_LATENCY+INI_LATENCY+NR_STAGES+CONV_LATENCY-1];
    localparam EXC_LO  = 0;
    localparam FRM_LO  = EXC_LO  + 5;
    localparam SGN_LO  = FRM_LO  + INST_FRM_BITS;
    localparam EXP_LO  = SGN_LO  + 1;
    localparam DS_LO   = EXP_LO  + EXP_W;                  
    localparam W_LO    = DS_LO   + W_BITS;                 
    localparam WC_LO   = W_LO    + CS_BITS;                
    localparam NRO_LO  = WC_LO   + CS_BITS;                
    localparam ISD_LO  = NRO_LO  + 1;                      
    localparam STAGE_W = ISD_LO  + 1;
    wire [EXP_W-1:0] BIAS = is_d ? EXP_W'(1023) : EXP_W'(127);
    localparam DAZ = (SUBNORM_ENABLE == 0);
    wire [FLEN-1:0] da;
    if (HAS_D) begin : g_daz
        wire as = is_d ? ((dataa[62:52]=='0) && (|dataa[51:0])) : ((dataa[30:23]=='0) && (|dataa[22:0]));
        assign da = (DAZ & as) ? {dataa[FLEN-1], {(FLEN-1){1'b0}}} : dataa;
    end else begin : g_daz_s
        wire as = (dataa[30:23]=='0) && (|dataa[22:0]);
        assign da = (DAZ & as) ? {dataa[31], 31'b0} : dataa;
    end
    wire s_a = is_d ? da[FLEN-1] : da[31];
    wire ea_allones, ea_zero, ma_nz, ma_q;
    wire [SUPER_SIG-1:0] siga_ljn;    
    wire signed [EXP_W-1:0] exp_a;
    wire        f32a_z  = (da[30:23] == 8'd0) && (da[22:0] == 23'd0);
    wire        f32a_sub= (da[30:23] == 8'd0) && (da[22:0] != 23'd0);
    wire [23:0] f32a_sig = {~(f32a_z | f32a_sub), da[22:0]};
    wire [4:0]  f32a_lzc;
    wire f32a_lvld;
    VX_lzc #(.N(24)) lz_f32a (.data_in(f32a_sig), .data_out(f32a_lzc), .valid_out(f32a_lvld));
    wire [23:0] f32a_norm = f32a_sub ? (f32a_sig << f32a_lzc) : f32a_sig;
    wire signed [EXP_W-1:0] f32a_exp = f32a_sub ? (EXP_W'(1) - EXP_W'(f32a_lzc)) : f32a_z ? '0 : EXP_W'(da[30:23]);
    if (HAS_D) begin : g_unpack_d
        wire        f64a_z  = (da[62:52] == 11'd0) && (da[51:0] == 52'd0);
        wire        f64a_sub= (da[62:52] == 11'd0) && (da[51:0] != 52'd0);
        wire [52:0] f64a_sig = {~(f64a_z | f64a_sub), da[51:0]};
        wire [5:0]  f64a_lzc;
        wire f64a_lvld;
        VX_lzc #(.N(53)) lz_f64a (.data_in(f64a_sig), .data_out(f64a_lzc), .valid_out(f64a_lvld));
        wire [52:0] f64a_norm = f64a_sub ? (f64a_sig << f64a_lzc) : f64a_sig;
        wire signed [EXP_W-1:0] f64a_exp = f64a_sub ? (EXP_W'(1) - EXP_W'(f64a_lzc)) : f64a_z ? '0 : EXP_W'(da[62:52]);
        assign ea_allones = is_d ? (&da[62:52]) : (&da[30:23]);
        assign ea_zero    = is_d ? f64a_z  : f32a_z;
        assign ma_nz      = is_d ? (|da[51:0]) : (|da[22:0]);
        assign ma_q       = is_d ? da[51] : da[22];    
        assign siga_ljn   = is_d ? f64a_norm : {f32a_norm, {(SUPER_SIG-24){1'b0}}};
        assign exp_a      = is_d ? f64a_exp : f32a_exp;
    end else begin : g_unpack_s
        assign ea_allones = &da[30:23];
        assign ea_zero    = f32a_z;
        assign ma_nz      = |da[22:0];
        assign ma_q       = da[22];
        assign siga_ljn   = f32a_norm;
        assign exp_a      = f32a_exp;
    end
    wire nan_a  = ea_allones &  ma_nz;
    wire inf_a  = ea_allones & ~ma_nz;
    wire zero_a = ea_zero    & ~ma_nz;
    wire snan_a = nan_a & ~ma_q;
    wire signed [EXP_W-1:0] exp_r0_sqrt = ($signed(exp_a) + BIAS) >>> 1;
    wire nv0_sq   = snan_a | (s_a & ~nan_a & ~zero_a);
    wire rnan_sq  = nan_a | nv0_sq;
    wire rinf_sq  = inf_a & ~rnan_sq;
    wire rzro_sq  = zero_a & ~rnan_sq;
    wire [4:0] exc0_sq  = EXCEPT_ENABLE ? {rnan_sq, rinf_sq, rzro_sq, 1'b0, nv0_sq} : 5'b0;
    wire sign_r0_sq = zero_a & s_a;    
    wire ea_lsb_sq = exp_a[0];
    wire is_scale2_sq = ~ea_lsb_sq;
    wire [2:0] top3_man = siga_ljn[SUPER_SIG-2 -: 3];
    wire nr_offset0_sq = is_scale2_sq & (|top3_man);
    wire [SUPER_MAN-1:0] man_a = siga_ljn[SUPER_MAN-1:0];
    wire [W_BITS-1:0] manSC1 = W_BITS'(man_a) << (SCALE_SQRT + 1);   
    wire [W_BITS-1:0] S0_sq = nr_offset0_sq ? W_BITS'(3) << (SQRT_LEAD - 1)   
                                            : W_BITS'(1) << SQRT_LEAD;         
    wire [W_BITS-1:0] W0_sq = !is_scale2_sq  ? (W_BITS'(man_a) << SCALE_SQRT)               
                             : !nr_offset0_sq ? ((W_BITS'(1) << SQRT_LEAD) + manSC1)         
                             :                  (manSC1 - (W_BITS'(1) << (SUPER_SIG + SCALE_SQRT - 3)));  
    localparam INI_EXPS_LO  = 0;
    localparam INI_SGNS_LO  = INI_EXPS_LO  + EXP_W;
    localparam INI_NRO_LO   = INI_SGNS_LO  + 1;
    localparam INI_W0SQ_LO  = INI_NRO_LO   + 1;
    localparam INI_S0SQ_LO  = INI_W0SQ_LO  + W_BITS;
    localparam INI_EXCSQ_LO = INI_S0SQ_LO  + W_BITS;
    localparam INI_FRM_LO   = INI_EXCSQ_LO + 5;
    localparam INI_ISD_LO   = INI_FRM_LO   + INST_FRM_BITS;
    localparam INI_W        = INI_ISD_LO   + 1;
    wire [INI_W-1:0] ini_in;
    assign ini_in[INI_EXPS_LO  +: EXP_W]         = exp_r0_sqrt;
    assign ini_in[INI_SGNS_LO]                   = sign_r0_sq;
    assign ini_in[INI_NRO_LO]                    = nr_offset0_sq;
    assign ini_in[INI_W0SQ_LO  +: W_BITS]        = W0_sq;
    assign ini_in[INI_S0SQ_LO  +: W_BITS]        = S0_sq;
    assign ini_in[INI_EXCSQ_LO +: 5]             = exc0_sq;
    assign ini_in[INI_FRM_LO   +: INST_FRM_BITS] = frm;
    assign ini_in[INI_ISD_LO]                    = is_d;
    wire [INI_W-1:0] ini_out;
    VX_pipe_register #(.DATAW (INI_W), .DEPTH (1)) pre_reg (
        .clk (clk), .reset (reset), .enable (enable && mask),
        .data_in (ini_in), .data_out (ini_out)
    );
    wire [EXP_W-1:0]         i_exp_sq  = ini_out[INI_EXPS_LO  +: EXP_W];
    wire                     i_sgn_sq  = ini_out[INI_SGNS_LO];
    wire                     i_nro_sq  = ini_out[INI_NRO_LO];
    wire [W_BITS-1:0]        i_W0_sq   = ini_out[INI_W0SQ_LO  +: W_BITS];
    wire [W_BITS-1:0]        i_S0_sq   = ini_out[INI_S0SQ_LO  +: W_BITS];
    wire [4:0]               i_exc_sq  = ini_out[INI_EXCSQ_LO +: 5];
    wire [INST_FRM_BITS-1:0] i_frm     = ini_out[INI_FRM_LO   +: INST_FRM_BITS];
    wire                     i_isd     = ini_out[INI_ISD_LO];
    wire [STAGE_W-1:0] srt_stage [0:NR_STAGES];
    wire [STAGE_W-1:0] pre_in;
    assign pre_in[W_LO  +: CS_BITS]        = {1'b0, i_W0_sq};
    assign pre_in[WC_LO +: CS_BITS]        = '0;
    assign pre_in[DS_LO +: W_BITS]         = i_S0_sq;
    assign pre_in[EXP_LO +: EXP_W]         = i_exp_sq;
    assign pre_in[SGN_LO]                  = i_sgn_sq;
    assign pre_in[FRM_LO +: INST_FRM_BITS] = i_frm;
    assign pre_in[EXC_LO +: 5]             = i_exc_sq;
    assign pre_in[NRO_LO]                  = i_nro_sq;
    assign pre_in[ISD_LO]                  = i_isd;
    VX_pipe_register #(.DATAW (STAGE_W), .DEPTH (1)) ini_reg (
        .clk (clk), .reset (reset), .enable (enable && valid_ini),
        .data_in (pre_in), .data_out (srt_stage[0])
    );
    for (genvar k = 0; k < NR_STAGES; k++) begin : g_srt
        localparam [W_BITS-1:0] ULP_A_NRO0 = W_BITS'(1) << (SUPER_SIG + SCALE_SQRT - 2 - 2*k);
        localparam [W_BITS-1:0] ULP_B_NRO0 = W_BITS'(1) << (SUPER_SIG + SCALE_SQRT - 3 - 2*k);
        localparam [W_BITS-1:0] ULP_A_NRO1 = W_BITS'(1) << (SUPER_SIG + SCALE_SQRT - 3 - 2*k);
        localparam [W_BITS-1:0] ULP_B_NRO1 = W_BITS'(1) << (SUPER_SIG + SCALE_SQRT - 4 - 2*k);
        wire [CS_BITS-1:0]       Ws_in  = srt_stage[k][W_LO  +: CS_BITS];
        wire [CS_BITS-1:0]       Wc_in  = srt_stage[k][WC_LO +: CS_BITS];
        wire [W_BITS-1:0]        DS_in  = srt_stage[k][DS_LO +: W_BITS];
        wire [EXP_W-1:0]         exp_in = srt_stage[k][EXP_LO +: EXP_W];
        wire                     sgn_in = srt_stage[k][SGN_LO];
        wire [INST_FRM_BITS-1:0] frm_in = srt_stage[k][FRM_LO +: INST_FRM_BITS];
        wire [4:0]               exc_in = srt_stage[k][EXC_LO +: 5];
        wire                     nro_in = srt_stage[k][NRO_LO];
        wire                     isd_in = srt_stage[k][ISD_LO];
        wire [W_BITS-1:0] ulp_a = nro_in ? ULP_A_NRO1 : ULP_A_NRO0;
        wire [W_BITS-1:0] ulp_b = nro_in ? ULP_B_NRO1 : ULP_B_NRO0;
        wire [W_BITS-1:0] D_S_a30 = nro_in ? DS_in : {DS_in[W_BITS-2:0], 1'b0};
        wire [W_BITS-1:0] D_ulp_a = nro_in ? (ulp_a >> 1) : ulp_a;
        wire [W_BITS-1:0] val_a_add = D_S_a30 - D_ulp_a;
        wire [W_BITS-1:0] val_a_neg = D_S_a30 + D_ulp_a;
        wire [W_BITS-1:0] DS_a_plus  = DS_in + ulp_a;
        wire [W_BITS-1:0] DS_a_minus = DS_in - ulp_a;
        wire [CS_BITS:0] W_a_sum = {1'b0, Ws_in} + {1'b0, Wc_in};
        wire q_a = ~W_a_sum[CS_BITS-1];
        wire [CS_BITS-1:0] X_a    = q_a ? {1'b1, ~val_a_neg} : {1'b0, val_a_add};
        wire [CS_BITS-1:0] W2s_a  = {Ws_in[CS_BITS-2:0], q_a};
        wire [CS_BITS-1:0] W2c_a  = {Wc_in[CS_BITS-2:0], 1'b0};
        wire [CS_BITS-1:0] Ws_a   = W2s_a ^ W2c_a ^ X_a;
        wire [W_BITS-1:0]  Wca_raw = (W2s_a[W_BITS-1:0] & W2c_a[W_BITS-1:0]) | (W2c_a[W_BITS-1:0] & X_a[W_BITS-1:0]) | (W2s_a[W_BITS-1:0] & X_a[W_BITS-1:0]);
        wire [CS_BITS-1:0] Wc_a   = {Wca_raw, 1'b0};
        wire [W_BITS-1:0] DS_a = q_a ? DS_a_plus : DS_a_minus;
        wire [W_BITS-1:0] D_S_b30 = nro_in ? DS_a : {DS_a[W_BITS-2:0], 1'b0};
        wire [W_BITS-1:0] D_ulp_b = nro_in ? (ulp_b >> 1) : ulp_b;
        wire [W_BITS-1:0] val_b_add = D_S_b30 - D_ulp_b;
        wire [W_BITS-1:0] val_b_neg = D_S_b30 + D_ulp_b;
        wire [W_BITS-1:0] DS_b_plus  = DS_a + ulp_b;
        wire [W_BITS-1:0] DS_b_minus = DS_a - ulp_b;
        wire [CS_BITS:0] W_b_sum = {1'b0, Ws_a} + {1'b0, Wc_a};
        wire q_b = ~W_b_sum[CS_BITS-1];
        wire [CS_BITS-1:0] X_b    = q_b ? {1'b1, ~val_b_neg} : {1'b0, val_b_add};
        wire [CS_BITS-1:0] W2s_b  = {Ws_a[CS_BITS-2:0], q_b};
        wire [CS_BITS-1:0] W2c_b  = {Wc_a[CS_BITS-2:0], 1'b0};
        wire [CS_BITS-1:0] Ws_b   = W2s_b ^ W2c_b ^ X_b;
        wire [W_BITS-1:0]  Wcb_raw = (W2s_b[W_BITS-1:0] & W2c_b[W_BITS-1:0]) | (W2c_b[W_BITS-1:0] & X_b[W_BITS-1:0]) | (W2s_b[W_BITS-1:0] & X_b[W_BITS-1:0]);
        wire [CS_BITS-1:0] Wc_b   = {Wcb_raw, 1'b0};
        wire [W_BITS-1:0] DS_b = q_b ? DS_b_plus : DS_b_minus;
        wire [STAGE_W-1:0] s_out;
        assign s_out[W_LO  +: CS_BITS]        = Ws_b;
        assign s_out[WC_LO +: CS_BITS]        = Wc_b;
        assign s_out[DS_LO +: W_BITS]         = DS_b;
        assign s_out[EXP_LO +: EXP_W]         = exp_in;
        assign s_out[SGN_LO]                  = sgn_in;
        assign s_out[FRM_LO +: INST_FRM_BITS] = frm_in;
        assign s_out[EXC_LO +: 5]             = exc_in;
        assign s_out[NRO_LO]                  = nro_in;
        assign s_out[ISD_LO]                  = isd_in;
        VX_pipe_register #(.DATAW (STAGE_W), .DEPTH (1)) srt_reg (
            .clk (clk), .reset (reset),
            .enable (enable && mask_pipe[PRE_LATENCY+INI_LATENCY-1+k]),
            .data_in (s_out), .data_out (srt_stage[k+1])
        );
    end
    wire [CS_BITS-1:0]       Ws_cv  = srt_stage[NR_STAGES][W_LO  +: CS_BITS];
    wire [CS_BITS-1:0]       Wc_cv  = srt_stage[NR_STAGES][WC_LO +: CS_BITS];
    wire [W_BITS-1:0]        DS_cv  = srt_stage[NR_STAGES][DS_LO +: W_BITS];
    wire [EXP_W-1:0]         exp_cv = srt_stage[NR_STAGES][EXP_LO +: EXP_W];
    wire                     sgn_cv = srt_stage[NR_STAGES][SGN_LO];
    wire [INST_FRM_BITS-1:0] frm_cv = srt_stage[NR_STAGES][FRM_LO +: INST_FRM_BITS];
    wire [4:0]               exc_cv = srt_stage[NR_STAGES][EXC_LO +: 5];
    wire                     nro_cv = srt_stage[NR_STAGES][NRO_LO];
    wire                     isd_cv = srt_stage[NR_STAGES][ISD_LO];
    wire signed [CS_BITS:0] W_cv_sum = $signed(Ws_cv) + $signed(Wc_cv);
    wire [W_BITS-1:0] W_cv = W_cv_sum[W_BITS-1:0];
    wire              W_neg_sq  = W_cv[W_BITS-1];
    wire [W_BITS-1:0] ulp_last  = nro_cv ? W_BITS'(1) : W_BITS'(2);
    wire [W_BITS-1:0] S_corr    = W_neg_sq ? (DS_cv - ulp_last) : DS_cv;
    wire [W_BITS:0]   W_cv_sx   = {W_cv[W_BITS-1], W_cv};
    wire [W_BITS:0]   W_D_sq    = nro_cv ? ({1'b0, DS_cv} - {1'b0, ulp_last})
                                         : ({DS_cv, 1'b0}  - {1'b0, ulp_last});
    wire [W_BITS:0]   W_corr_sq31 = W_neg_sq ? (W_cv_sx + W_D_sq) : W_cv_sx;
    wire sticky_sq_w  = (W_corr_sq31[W_BITS-1:0] != '0);
    wire [SUPER_SIG-1:0] man_sq_d   = S_corr[SQRT_LEAD -: SUPER_SIG];
    wire                 guard_sq_d = S_corr[SQRT_LEAD - SUPER_SIG];
    wire                 round_sq_d = S_corr[SQRT_LEAD - SUPER_SIG - 1];
    wire                 sticky_sq_d= (|S_corr[SQRT_LEAD - SUPER_SIG - 2 : 0]) | sticky_sq_w;
    wire [23:0] man_sq_s   = S_corr[SQRT_LEAD -: 24];
    wire        guard_sq_s = S_corr[SQRT_LEAD - 24];
    wire        round_sq_s = S_corr[SQRT_LEAD - 25];
    wire        sticky_sq_s = (|S_corr[SQRT_LEAD - 26 : 0]) | sticky_sq_w;
    wire signed [EXP_W-1:0] exp_res_sq = $signed(exp_cv);
    wire act_s = (HAS_D && !isd_cv);    
    wire [SUPER_SIG-1:0] man_cv_out   = act_s ? SUPER_SIG'(man_sq_s) : man_sq_d;
    wire                 guard_cv_out = act_s ? guard_sq_s   : guard_sq_d;
    wire                 round_cv_out = act_s ? round_sq_s   : round_sq_d;
    wire                 sticky_cv_out= act_s ? sticky_sq_s  : sticky_sq_d;
    wire signed [EXP_W-1:0] exp_res   = exp_res_sq;
    localparam CONV_W = SUPER_SIG + 1 + 1 + 1 + EXP_W + 1 + INST_FRM_BITS + 5 + 1;
    wire [CONV_W-1:0] conv_in = {man_cv_out, guard_cv_out, round_cv_out, sticky_cv_out,
                                  exp_res, sgn_cv, frm_cv, exc_cv, isd_cv};
    wire [CONV_W-1:0] conv_out;
    VX_pipe_register #(.DATAW (CONV_W), .DEPTH (1)) conv_reg (
        .clk (clk), .reset (reset), .enable (enable && valid_conv),
        .data_in (conv_in), .data_out (conv_out)
    );
    wire [SUPER_SIG-1:0]     s_man;
    wire                     s_guard, s_round, s_sticky;
    wire [EXP_W-1:0]         s_exp_bits;
    wire                     s_sign;
    wire [INST_FRM_BITS-1:0] s_frm;
    wire [4:0]               s_exc;
    wire                     s_isd;
    assign {s_man, s_guard, s_round, s_sticky, s_exp_bits, s_sign, s_frm, s_exc, s_isd} = conv_out;
    wire signed [EXP_W-1:0] s_exp = $signed(s_exp_bits);
    wire act_d = HAS_D ? s_isd : 1'b0;    
    wire is_nan  = s_exc[4];
    wire is_inf  = s_exc[3];
    wire is_zero = s_exc[2];
    wire dz_flag = s_exc[1];
    wire nv_flag = s_exc[0];
    localparam SH_W = $clog2(SUPER_SIG + 2) + 1;
    wire result_sub = ($signed(s_exp) <= 0) & ~is_nan & ~is_inf & ~is_zero;
    wire is_sub_res = (SUBNORM_ENABLE != 0) & result_sub;
    wire signed [EXP_W-1:0] denorm_amt = is_sub_res ? (EXP_W'(1) - s_exp) : '0;
    wire huge_denorm = is_sub_res & ($signed(denorm_amt) >= $signed(EXP_W'(SUPER_SIG + 1)));
    wire [SH_W-1:0] dsh = huge_denorm ? SH_W'(SUPER_SIG) : SH_W'(denorm_amt);
    wire [SUPER_SIG-1:0] below_gmsk = (dsh <= 1) ? '0 : ((SUPER_SIG'(1) << (dsh - 1)) - SUPER_SIG'(1));
    wire [SUPER_SIG-1:0] sub_man = s_man >> dsh;
    wire sub_guard  = (dsh == 0)  ? s_guard
                    : huge_denorm ? 1'b0
                                  : s_man[dsh - 1];
    wire sub_sticky = (dsh == 0) ? (s_round | s_sticky)
                    : ((huge_denorm ? (|s_man) : (|(s_man & below_gmsk))) | s_guard | s_round | s_sticky);
    wire [SUPER_SIG-1:0] abs_rounded;
    wire        round_sign, exact_zero;
    VX_fp_rounding #(.DAT_WIDTH(SUPER_SIG)) u_rnd (
        .abs_value_i            (sub_man),
        .sign_i                 (s_sign),
        .round_sticky_bits_i    ({sub_guard, sub_sticky}),
        .rnd_mode_i             (s_frm),
        .effective_subtraction_i(1'b0),
        .abs_rounded_o          (abs_rounded),
        .sign_o                 (round_sign),
        .exact_zero_o           (exact_zero)
    );
    wire sub_carry = abs_rounded[SUPER_MAN];
    wire norm_carry;
    if (HAS_D) begin : g_rcarry_d
        wire rc_d = (abs_rounded == '0) & (sub_man != '0);  
        wire rc_s = abs_rounded[24];                        
        assign norm_carry = act_d ? rc_d : rc_s;
    end else begin : g_rcarry_s
        assign norm_carry = (abs_rounded == '0) & (sub_man != '0);  
    end
    wire signed [EXP_W-1:0] fin_exp = is_sub_res ? (sub_carry ? EXP_W'(1) : '0)
                                                 : (s_exp + (norm_carry ? EXP_W'(1) : '0));
    wire [SUPER_MAN-1:0] fin_man_d = abs_rounded[SUPER_MAN-1:0];
    wire [22:0]          fin_man_s = abs_rounded[22:0];
    wire [EXP_W-1:0] act_allones = act_d ? EXP_W'(2047) : EXP_W'(255);
    wire of_flag = ($signed(fin_exp) >= $signed(act_allones)) & ~is_nan & ~is_inf;
    wire nx_flag = (sub_guard | sub_sticky) & ~is_nan & ~is_inf & ~is_zero;
    wire uf_flag = result_sub & nx_flag;
    wire ftz_flush = result_sub & (SUBNORM_ENABLE == 0);
    wire ovf_to_max = (s_frm == INST_FRM_RTZ)
                    | (s_frm == INST_FRM_RDN & ~round_sign)
                    | (s_frm == INST_FRM_RUP &  round_sign);
    wire [31:0] nan_s     = 32'h7FC00000;
    wire [31:0] inf_s     = {round_sign, 8'hFF, 23'd0};
    wire [31:0] maxnorm_s = {round_sign, 8'hFE, 23'h7FFFFF};
    wire [31:0] zero_s    = {round_sign, 31'd0};
    wire [31:0] norm_s    = {round_sign, fin_exp[7:0], fin_man_s};
    reg [31:0] res_s;
    always @(*) begin
        if (is_nan)                              res_s = nan_s;
        else if (is_inf)                         res_s = inf_s;
        else if (of_flag)                        res_s = ovf_to_max ? maxnorm_s : inf_s;
        else if (is_zero | exact_zero | ftz_flush) res_s = zero_s;
        else                                     res_s = norm_s;
    end
    wire [FLEN-1:0] nrm_result;
    if (HAS_D) begin : g_pack_d
        wire [63:0] nan_d     = 64'h7FF8000000000000;
        wire [63:0] inf_d     = {round_sign, 11'h7FF, 52'd0};
        wire [63:0] maxnorm_d = {round_sign, 11'h7FE, 52'hFFFFFFFFFFFFF};
        wire [63:0] zero_d    = {round_sign, 63'd0};
        wire [63:0] norm_d    = {round_sign, fin_exp[10:0], fin_man_d};
        reg [63:0] res_d;
        always @(*) begin
            if (is_nan)                              res_d = nan_d;
            else if (is_inf)                         res_d = inf_d;
            else if (of_flag)                        res_d = ovf_to_max ? maxnorm_d : inf_d;
            else if (is_zero | exact_zero | ftz_flush) res_d = zero_d;
            else                                     res_d = norm_d;
        end
        assign nrm_result = act_d ? FLEN'(res_d) : {{(FLEN-32){1'b1}}, res_s};
    end else begin : g_pack_s
        assign nrm_result = FLEN'(res_s);
    end
    fflags_t nrm_fflags;
    assign nrm_fflags.NV = EXCEPT_ENABLE & nv_flag;
    assign nrm_fflags.DZ = EXCEPT_ENABLE & dz_flag;
    assign nrm_fflags.OF = EXCEPT_ENABLE & of_flag;
    assign nrm_fflags.UF = EXCEPT_ENABLE & uf_flag;
    assign nrm_fflags.NX = EXCEPT_ENABLE & (nx_flag | of_flag | uf_flag);
    VX_pipe_register #(.DATAW (FLEN + $bits(VX_fpu_pkg::fflags_t)), .DEPTH (1)) nrm_reg (
        .clk (clk), .reset (reset), .enable (enable && valid_nrm),
        .data_in  ({nrm_result, nrm_fflags}),
        .data_out ({result,     fflags})
    );
endmodule
