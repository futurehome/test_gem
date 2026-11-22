module VX_fdivsqrt_unit import VX_gpu_pkg::*, VX_fpu_pkg::*; #(
    parameter LATENCY = 30,
    parameter FLEN    = 32
) (
    input  wire clk,
    input  wire reset,
    input  wire enable,
    input  wire mask,
    input  wire [INST_FMT_BITS-1:0] fmt,
    input  wire [INST_FRM_BITS-1:0] frm,
    input  wire [FLEN-1:0] dataa,    
    input  wire [FLEN-1:0] datab,    
    input  wire        is_sqrt,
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
    localparam SCALE_DIV  = 5;
    localparam SCALE_SQRT = (SUPER_SIG % 2 == 1) ? 5 : 4;  
    localparam W_BITS   = SUPER_SIG + SCALE_DIV + 1;       
    localparam CS_BITS  = W_BITS + 1;                      
    localparam NR_BITS  = (SUPER_SIG + 2) + ((SUPER_SIG + 2) % 2);  
    localparam NR_STAGES = NR_BITS / 2;                   
    localparam SRT_STAGES = 2 * NR_STAGES;                
    localparam EXP_W    = HAS_D ? 14 : 10;                
    localparam SH_W     = $clog2(SUPER_SIG + 2) + 1;       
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
    wire valid_conv = mask_pipe[PRE_LATENCY+INI_LATENCY+SRT_STAGES-1];
    wire valid_nrm  = mask_pipe[PRE_LATENCY+INI_LATENCY+SRT_STAGES+CONV_LATENCY-1];
    localparam EXC_LO  = 0;
    localparam FRM_LO  = EXC_LO  + 5;
    localparam SGN_LO  = FRM_LO  + INST_FRM_BITS;
    localparam EXP_LO  = SGN_LO  + 1;
    localparam QI_LO   = EXP_LO  + EXP_W;
    localparam QB_LO   = QI_LO   + 1;
    localparam DS_LO   = QB_LO   + NR_BITS;                
    localparam W_LO    = DS_LO   + W_BITS;                 
    localparam WC_LO   = W_LO    + CS_BITS;                
    localparam NRO_LO  = WC_LO   + CS_BITS;                
    localparam SQ_LO   = NRO_LO  + 1;                      
    localparam ISD_LO  = SQ_LO   + 1;                      
    localparam STAGE_W = ISD_LO  + 1;
    wire [EXP_W-1:0] BIAS = is_d ? EXP_W'(1023) : EXP_W'(127);
    wire s_a = is_d ? dataa[FLEN-1] : dataa[31];
    wire s_b = is_d ? datab[FLEN-1] : datab[31];
    wire ea_allones, eb_allones, ea_zero, eb_zero, ma_nz, mb_nz, ma_q, mb_q;
    wire [SUPER_SIG-1:0] siga_ljn, sigb_ljn;    
    wire signed [EXP_W-1:0] exp_a, exp_b;
    wire        f32a_z  = (dataa[30:23] == 8'd0) && (dataa[22:0] == 23'd0);
    wire        f32a_sub= (dataa[30:23] == 8'd0) && (dataa[22:0] != 23'd0);
    wire        f32b_z  = (datab[30:23] == 8'd0) && (datab[22:0] == 23'd0);
    wire        f32b_sub= (datab[30:23] == 8'd0) && (datab[22:0] != 23'd0);
    wire [23:0] f32a_sig = {~(f32a_z | f32a_sub), dataa[22:0]};
    wire [23:0] f32b_sig = {~(f32b_z | f32b_sub), datab[22:0]};
    wire [4:0]  f32a_lzc, f32b_lzc;
    wire f32a_lvld, f32b_lvld;
    VX_lzc #(.N(24)) lz_f32a (.data_in(f32a_sig), .data_out(f32a_lzc), .valid_out(f32a_lvld));
    VX_lzc #(.N(24)) lz_f32b (.data_in(f32b_sig), .data_out(f32b_lzc), .valid_out(f32b_lvld));
    wire [23:0] f32a_norm = f32a_sub ? (f32a_sig << f32a_lzc) : f32a_sig;
    wire [23:0] f32b_norm = f32b_sub ? (f32b_sig << f32b_lzc) : f32b_sig;
    wire signed [EXP_W-1:0] f32a_exp = f32a_sub ? (EXP_W'(1) - EXP_W'(f32a_lzc)) : f32a_z ? '0 : EXP_W'(dataa[30:23]);
    wire signed [EXP_W-1:0] f32b_exp = f32b_sub ? (EXP_W'(1) - EXP_W'(f32b_lzc)) : f32b_z ? '0 : EXP_W'(datab[30:23]);
    if (HAS_D) begin : g_unpack_d
        wire        f64a_z  = (dataa[62:52] == 11'd0) && (dataa[51:0] == 52'd0);
        wire        f64a_sub= (dataa[62:52] == 11'd0) && (dataa[51:0] != 52'd0);
        wire        f64b_z  = (datab[62:52] == 11'd0) && (datab[51:0] == 52'd0);
        wire        f64b_sub= (datab[62:52] == 11'd0) && (datab[51:0] != 52'd0);
        wire [52:0] f64a_sig = {~(f64a_z | f64a_sub), dataa[51:0]};
        wire [52:0] f64b_sig = {~(f64b_z | f64b_sub), datab[51:0]};
        wire [5:0]  f64a_lzc, f64b_lzc;
        wire f64a_lvld, f64b_lvld;
        VX_lzc #(.N(53)) lz_f64a (.data_in(f64a_sig), .data_out(f64a_lzc), .valid_out(f64a_lvld));
        VX_lzc #(.N(53)) lz_f64b (.data_in(f64b_sig), .data_out(f64b_lzc), .valid_out(f64b_lvld));
        wire [52:0] f64a_norm = f64a_sub ? (f64a_sig << f64a_lzc) : f64a_sig;
        wire [52:0] f64b_norm = f64b_sub ? (f64b_sig << f64b_lzc) : f64b_sig;
        wire signed [EXP_W-1:0] f64a_exp = f64a_sub ? (EXP_W'(1) - EXP_W'(f64a_lzc)) : f64a_z ? '0 : EXP_W'(dataa[62:52]);
        wire signed [EXP_W-1:0] f64b_exp = f64b_sub ? (EXP_W'(1) - EXP_W'(f64b_lzc)) : f64b_z ? '0 : EXP_W'(datab[62:52]);
        assign ea_allones = is_d ? (&dataa[62:52]) : (&dataa[30:23]);
        assign eb_allones = is_d ? (&datab[62:52]) : (&datab[30:23]);
        assign ea_zero    = is_d ? f64a_z  : f32a_z;
        assign eb_zero    = is_d ? f64b_z  : f32b_z;
        assign ma_nz      = is_d ? (|dataa[51:0]) : (|dataa[22:0]);
        assign mb_nz      = is_d ? (|datab[51:0]) : (|datab[22:0]);
        assign ma_q       = is_d ? dataa[51] : dataa[22];    
        assign mb_q       = is_d ? datab[51] : datab[22];
        assign siga_ljn   = is_d ? f64a_norm : {f32a_norm, {(SUPER_SIG-24){1'b0}}};
        assign sigb_ljn   = is_d ? f64b_norm : {f32b_norm, {(SUPER_SIG-24){1'b0}}};
        assign exp_a      = is_d ? f64a_exp : f32a_exp;
        assign exp_b      = is_d ? f64b_exp : f32b_exp;
    end else begin : g_unpack_s
        assign ea_allones = &dataa[30:23];
        assign eb_allones = &datab[30:23];
        assign ea_zero    = f32a_z;
        assign eb_zero    = f32b_z;
        assign ma_nz      = |dataa[22:0];
        assign mb_nz      = |datab[22:0];
        assign ma_q       = dataa[22];
        assign mb_q       = datab[22];
        assign siga_ljn   = f32a_norm;
        assign sigb_ljn   = f32b_norm;
        assign exp_a      = f32a_exp;
        assign exp_b      = f32b_exp;
    end
    wire nan_a  = ea_allones &  ma_nz;
    wire nan_b  = eb_allones &  mb_nz;
    wire inf_a  = ea_allones & ~ma_nz;
    wire inf_b  = eb_allones & ~mb_nz;
    wire zero_a = ea_zero    & ~ma_nz;
    wire zero_b = eb_zero    & ~mb_nz;
    wire snan_a = nan_a & ~ma_q;
    wire snan_b = nan_b & ~mb_q;
    wire        sign_r0_div  = s_a ^ s_b;
    wire signed [EXP_W-1:0] exp_r0_div = exp_a - exp_b + BIAS;
    wire nv0_div  = snan_a | snan_b | (zero_a & zero_b) | (inf_a & inf_b);
    wire dz0_div  = zero_b & ~nan_a & ~nan_b & ~zero_a & ~inf_a;  
    wire rnan_div = nan_a | nan_b | nv0_div;
    wire rinf_div = (inf_a | zero_b) & ~rnan_div;
    wire rzro_div = (zero_a | inf_b) & ~rnan_div;
    wire [4:0] exc0_div = {rnan_div, rinf_div, rzro_div, dz0_div, nv0_div};
    wire signed [EXP_W-1:0] exp_r0_sqrt = ($signed(exp_a) + BIAS) >>> 1;
    wire nv0_sq   = snan_a | (s_a & ~nan_a & ~zero_a);
    wire rnan_sq  = nan_a | nv0_sq;
    wire rinf_sq  = inf_a & ~rnan_sq;
    wire rzro_sq  = zero_a & ~rnan_sq;
    wire [4:0] exc0_sq  = {rnan_sq, rinf_sq, rzro_sq, 1'b0, nv0_sq};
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
    localparam INI_SIG_LO   = 0;
    localparam INI_SIGB_LO  = INI_SIG_LO   + SUPER_SIG;
    localparam INI_EXPD_LO  = INI_SIGB_LO  + SUPER_SIG;
    localparam INI_EXPS_LO  = INI_EXPD_LO  + EXP_W;
    localparam INI_SGND_LO  = INI_EXPS_LO  + EXP_W;
    localparam INI_SGNS_LO  = INI_SGND_LO  + 1;
    localparam INI_NRO_LO   = INI_SGNS_LO  + 1;
    localparam INI_W0SQ_LO  = INI_NRO_LO   + 1;
    localparam INI_S0SQ_LO  = INI_W0SQ_LO  + W_BITS;
    localparam INI_EXCDV_LO = INI_S0SQ_LO  + W_BITS;
    localparam INI_EXCSQ_LO = INI_EXCDV_LO + 5;
    localparam INI_FRM_LO   = INI_EXCSQ_LO + 5;
    localparam INI_SQRT_LO  = INI_FRM_LO   + INST_FRM_BITS;
    localparam INI_ISD_LO   = INI_SQRT_LO  + 1;
    localparam INI_W        = INI_ISD_LO   + 1;
    wire [INI_W-1:0] ini_in;
    assign ini_in[INI_SIG_LO   +: SUPER_SIG]     = siga_ljn;
    assign ini_in[INI_SIGB_LO  +: SUPER_SIG]     = sigb_ljn;
    assign ini_in[INI_EXPD_LO  +: EXP_W]         = exp_r0_div;
    assign ini_in[INI_EXPS_LO  +: EXP_W]         = exp_r0_sqrt;
    assign ini_in[INI_SGND_LO]                   = sign_r0_div;
    assign ini_in[INI_SGNS_LO]                   = sign_r0_sq;
    assign ini_in[INI_NRO_LO]                    = nr_offset0_sq;
    assign ini_in[INI_W0SQ_LO  +: W_BITS]        = W0_sq;
    assign ini_in[INI_S0SQ_LO  +: W_BITS]        = S0_sq;
    assign ini_in[INI_EXCDV_LO +: 5]             = exc0_div;
    assign ini_in[INI_EXCSQ_LO +: 5]             = exc0_sq;
    assign ini_in[INI_FRM_LO   +: INST_FRM_BITS] = frm;
    assign ini_in[INI_SQRT_LO]                   = is_sqrt;
    assign ini_in[INI_ISD_LO]                    = is_d;
    wire [INI_W-1:0] ini_out;
    VX_pipe_register #(.DATAW (INI_W), .DEPTH (1)) pre_reg (
        .clk (clk), .reset (reset), .enable (enable && mask),
        .data_in (ini_in), .data_out (ini_out)
    );
    wire [SUPER_SIG-1:0]     i_sig_a   = ini_out[INI_SIG_LO   +: SUPER_SIG];
    wire [SUPER_SIG-1:0]     i_sig_b   = ini_out[INI_SIGB_LO  +: SUPER_SIG];
    wire [EXP_W-1:0]         i_exp_div = ini_out[INI_EXPD_LO  +: EXP_W];
    wire [EXP_W-1:0]         i_exp_sq  = ini_out[INI_EXPS_LO  +: EXP_W];
    wire                     i_sgn_div = ini_out[INI_SGND_LO];
    wire                     i_sgn_sq  = ini_out[INI_SGNS_LO];
    wire                     i_nro_sq  = ini_out[INI_NRO_LO];
    wire [W_BITS-1:0]        i_W0_sq   = ini_out[INI_W0SQ_LO  +: W_BITS];
    wire [W_BITS-1:0]        i_S0_sq   = ini_out[INI_S0SQ_LO  +: W_BITS];
    wire [4:0]               i_exc_div = ini_out[INI_EXCDV_LO +: 5];
    wire [4:0]               i_exc_sq  = ini_out[INI_EXCSQ_LO +: 5];
    wire [INST_FRM_BITS-1:0] i_frm     = ini_out[INI_FRM_LO   +: INST_FRM_BITS];
    wire                     i_sqrt    = ini_out[INI_SQRT_LO];
    wire                     i_isd     = ini_out[INI_ISD_LO];
    wire [W_BITS-1:0]    i_D0_div     = {1'b0, i_sig_b, {SCALE_DIV{1'b0}}};
    wire                 i_q_int0_div = (i_sig_a >= i_sig_b);
    wire [SUPER_SIG-1:0] i_pre_diff   = i_sig_a - (i_q_int0_div ? i_sig_b : {SUPER_SIG{1'b0}});
    wire [W_BITS-1:0]    i_W0_div     = {1'b0, i_pre_diff, {SCALE_DIV{1'b0}}};
    wire [STAGE_W-1:0] srt_stage [0:SRT_STAGES];
    wire [STAGE_W-1:0] pre_in;
    assign pre_in[W_LO  +: CS_BITS]        = i_sqrt ? {1'b0, i_W0_sq} : {1'b0, i_W0_div};
    assign pre_in[WC_LO +: CS_BITS]        = '0;
    assign pre_in[DS_LO +: W_BITS]         = i_sqrt ? i_S0_sq  : i_D0_div;
    assign pre_in[QB_LO +: NR_BITS]        = {NR_BITS{1'b0}};
    assign pre_in[QI_LO]                   = i_sqrt ? 1'b1     : i_q_int0_div;
    assign pre_in[EXP_LO +: EXP_W]         = i_sqrt ? i_exp_sq : i_exp_div;
    assign pre_in[SGN_LO]                  = i_sqrt ? i_sgn_sq : i_sgn_div;
    assign pre_in[FRM_LO +: INST_FRM_BITS] = i_frm;
    assign pre_in[EXC_LO +: 5]             = i_sqrt ? i_exc_sq : i_exc_div;
    assign pre_in[NRO_LO]                  = i_sqrt ? i_nro_sq : 1'b0;
    assign pre_in[SQ_LO]                   = i_sqrt;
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
        wire [CS_BITS-1:0]       Ws_in  = srt_stage[2*k][W_LO  +: CS_BITS];
        wire [CS_BITS-1:0]       Wc_in  = srt_stage[2*k][WC_LO +: CS_BITS];
        wire [W_BITS-1:0]        DS_in  = srt_stage[2*k][DS_LO +: W_BITS];
        wire [NR_BITS-1:0]       qb_in  = srt_stage[2*k][QB_LO +: NR_BITS];
        wire                     qi_in  = srt_stage[2*k][QI_LO];
        wire [EXP_W-1:0]         exp_in = srt_stage[2*k][EXP_LO +: EXP_W];
        wire                     sgn_in = srt_stage[2*k][SGN_LO];
        wire [INST_FRM_BITS-1:0] frm_in = srt_stage[2*k][FRM_LO +: INST_FRM_BITS];
        wire [4:0]               exc_in = srt_stage[2*k][EXC_LO +: 5];
        wire                     nro_in = srt_stage[2*k][NRO_LO];
        wire                     sq_in  = srt_stage[2*k][SQ_LO];
        wire                     isd_in = srt_stage[2*k][ISD_LO];
        wire [W_BITS-1:0] ulp_a = nro_in ? ULP_A_NRO1 : ULP_A_NRO0;
        wire [W_BITS-1:0] D_S_a30 = sq_in ? (nro_in ? DS_in : {DS_in[W_BITS-2:0], 1'b0}) : DS_in;
        wire [W_BITS-1:0] D_ulp_a = sq_in ? (nro_in ? (ulp_a >> 1) : ulp_a) : '0;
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
        wire [W_BITS-1:0] DS_a = sq_in ? (q_a ? DS_a_plus : DS_a_minus) : DS_in;
        wire [NR_BITS-1:0] qb_a = {qb_in[NR_BITS-2:0], q_a};
        wire [STAGE_W-1:0] s_out_a;
        assign s_out_a[W_LO  +: CS_BITS]        = Ws_a;
        assign s_out_a[WC_LO +: CS_BITS]        = Wc_a;
        assign s_out_a[DS_LO +: W_BITS]         = DS_a;
        assign s_out_a[QB_LO +: NR_BITS]        = qb_a;
        assign s_out_a[QI_LO]                   = qi_in;
        assign s_out_a[EXP_LO +: EXP_W]         = exp_in;
        assign s_out_a[SGN_LO]                  = sgn_in;
        assign s_out_a[FRM_LO +: INST_FRM_BITS] = frm_in;
        assign s_out_a[EXC_LO +: 5]             = exc_in;
        assign s_out_a[NRO_LO]                  = nro_in;
        assign s_out_a[SQ_LO]                   = sq_in;
        assign s_out_a[ISD_LO]                  = isd_in;
        VX_pipe_register #(.DATAW (STAGE_W), .DEPTH (1)) srt_reg_a (
            .clk (clk), .reset (reset),
            .enable (enable && mask_pipe[PRE_LATENCY+INI_LATENCY-1+2*k]),
            .data_in (s_out_a), .data_out (srt_stage[2*k+1])
        );
        wire [CS_BITS-1:0]       Ws_in2  = srt_stage[2*k+1][W_LO  +: CS_BITS];
        wire [CS_BITS-1:0]       Wc_in2  = srt_stage[2*k+1][WC_LO +: CS_BITS];
        wire [W_BITS-1:0]        DS_in2  = srt_stage[2*k+1][DS_LO +: W_BITS];
        wire [NR_BITS-1:0]       qb_in2  = srt_stage[2*k+1][QB_LO +: NR_BITS];
        wire                     qi_in2  = srt_stage[2*k+1][QI_LO];
        wire [EXP_W-1:0]         exp_in2 = srt_stage[2*k+1][EXP_LO +: EXP_W];
        wire                     sgn_in2 = srt_stage[2*k+1][SGN_LO];
        wire [INST_FRM_BITS-1:0] frm_in2 = srt_stage[2*k+1][FRM_LO +: INST_FRM_BITS];
        wire [4:0]               exc_in2 = srt_stage[2*k+1][EXC_LO +: 5];
        wire                     nro_in2 = srt_stage[2*k+1][NRO_LO];
        wire                     sq_in2  = srt_stage[2*k+1][SQ_LO];
        wire                     isd_in2 = srt_stage[2*k+1][ISD_LO];
        wire [W_BITS-1:0] ulp_b = nro_in2 ? ULP_B_NRO1 : ULP_B_NRO0;
        wire [W_BITS-1:0] D_S_b30 = sq_in2 ? (nro_in2 ? DS_in2 : {DS_in2[W_BITS-2:0], 1'b0}) : DS_in2;
        wire [W_BITS-1:0] D_ulp_b = sq_in2 ? (nro_in2 ? (ulp_b >> 1) : ulp_b) : '0;
        wire [W_BITS-1:0] val_b_add = D_S_b30 - D_ulp_b;
        wire [W_BITS-1:0] val_b_neg = D_S_b30 + D_ulp_b;
        wire [W_BITS-1:0] DS_b_plus  = DS_in2 + ulp_b;
        wire [W_BITS-1:0] DS_b_minus = DS_in2 - ulp_b;
        wire [CS_BITS:0] W_b_sum = {1'b0, Ws_in2} + {1'b0, Wc_in2};
        wire q_b = ~W_b_sum[CS_BITS-1];
        wire [CS_BITS-1:0] X_b    = q_b ? {1'b1, ~val_b_neg} : {1'b0, val_b_add};
        wire [W_BITS-1:0] DS_b = sq_in2 ? (q_b ? DS_b_plus : DS_b_minus) : DS_in2;
        wire [NR_BITS-1:0] qb_new = {qb_in2[NR_BITS-2:0], q_b};
        wire [STAGE_W-1:0] s_out_b;
        assign s_out_b[W_LO  +: CS_BITS]        = {W_b_sum[CS_BITS-2:0], q_b};
        assign s_out_b[WC_LO +: CS_BITS]        = X_b;
        assign s_out_b[DS_LO +: W_BITS]         = DS_b;
        assign s_out_b[QB_LO +: NR_BITS]        = qb_new;
        assign s_out_b[QI_LO]                   = qi_in2;
        assign s_out_b[EXP_LO +: EXP_W]         = exp_in2;
        assign s_out_b[SGN_LO]                  = sgn_in2;
        assign s_out_b[FRM_LO +: INST_FRM_BITS] = frm_in2;
        assign s_out_b[EXC_LO +: 5]             = exc_in2;
        assign s_out_b[NRO_LO]                  = nro_in2;
        assign s_out_b[SQ_LO]                   = sq_in2;
        assign s_out_b[ISD_LO]                  = isd_in2;
        VX_pipe_register #(.DATAW (STAGE_W), .DEPTH (1)) srt_reg_b (
            .clk (clk), .reset (reset),
            .enable (enable && mask_pipe[PRE_LATENCY+INI_LATENCY+2*k]),
            .data_in (s_out_b), .data_out (srt_stage[2*k+2])
        );
    end
    wire [CS_BITS-1:0]       Ws_cv  = srt_stage[SRT_STAGES][W_LO  +: CS_BITS];
    wire [CS_BITS-1:0]       Wc_cv  = srt_stage[SRT_STAGES][WC_LO +: CS_BITS];
    wire [W_BITS-1:0]        DS_cv  = srt_stage[SRT_STAGES][DS_LO +: W_BITS];
    wire [NR_BITS-1:0]       qb_cv  = srt_stage[SRT_STAGES][QB_LO +: NR_BITS];
    wire                     qi_cv  = srt_stage[SRT_STAGES][QI_LO];
    wire [EXP_W-1:0]         exp_cv = srt_stage[SRT_STAGES][EXP_LO +: EXP_W];
    wire                     sgn_cv = srt_stage[SRT_STAGES][SGN_LO];
    wire [INST_FRM_BITS-1:0] frm_cv = srt_stage[SRT_STAGES][FRM_LO +: INST_FRM_BITS];
    wire [4:0]               exc_cv = srt_stage[SRT_STAGES][EXC_LO +: 5];
    wire                     nro_cv = srt_stage[SRT_STAGES][NRO_LO];
    wire                     sq_cv  = srt_stage[SRT_STAGES][SQ_LO];
    wire                     isd_cv = srt_stage[SRT_STAGES][ISD_LO];
    wire signed [CS_BITS:0] W_cv_sum = $signed(Ws_cv) + $signed(Wc_cv);
    wire [W_BITS-1:0] W_cv = W_cv_sum[W_BITS-1:0];
    wire [NR_BITS:0] Q_frac = {qb_cv, 1'b0} - {1'b0, {NR_BITS{1'b1}}};
    wire [NR_BITS:0] Q_tot  = {qi_cv, Q_frac[NR_BITS-1:0]};
    wire              W_neg_div = W_cv[W_BITS-1];
    wire [NR_BITS:0]  Q_corr    = W_neg_div ? (Q_tot - 1'b1) : Q_tot;
    wire [W_BITS-1:0] W_corr_div = W_neg_div ? (W_cv + DS_cv) : W_cv;
    wire              sticky_div_r = (W_corr_div != '0);
    wire [NR_BITS:0] Q_rnd = qi_cv ? Q_corr : {Q_corr[NR_BITS-1:0], 1'b0};
    wire signed [EXP_W-1:0] exp_res_div = $signed(exp_cv) - (qi_cv ? '0 : EXP_W'(1));
    wire [SUPER_SIG-1:0] man_div_d  = Q_rnd[NR_BITS -: SUPER_SIG];
    wire                 guard_div_d= Q_rnd[NR_BITS - SUPER_SIG];
    wire                 round_div_d= Q_rnd[NR_BITS - SUPER_SIG - 1];
    wire                 sticky_div_d=(|Q_rnd[NR_BITS - SUPER_SIG - 2 : 0]) | sticky_div_r;
    wire [23:0] man_div_s   = Q_rnd[NR_BITS -: 24];
    wire        guard_div_s = Q_rnd[NR_BITS - 24];
    wire        round_div_s = Q_rnd[NR_BITS - 25];
    wire        sticky_div_s = (|Q_rnd[NR_BITS - 26 : 0]) | sticky_div_r;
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
    wire [SUPER_SIG-1:0] man_div = act_s ? SUPER_SIG'(man_div_s) : man_div_d;
    wire [SUPER_SIG-1:0] man_sq  = act_s ? SUPER_SIG'(man_sq_s)  : man_sq_d;
    wire guard_div  = act_s ? guard_div_s  : guard_div_d;
    wire round_div  = act_s ? round_div_s  : round_div_d;
    wire sticky_div = act_s ? sticky_div_s : sticky_div_d;
    wire guard_sq   = act_s ? guard_sq_s   : guard_sq_d;
    wire round_sq   = act_s ? round_sq_s   : round_sq_d;
    wire sticky_sq  = act_s ? sticky_sq_s  : sticky_sq_d;
    wire [SUPER_SIG-1:0] man_cv_out   = sq_cv ? man_sq    : man_div;
    wire                 guard_cv_out = sq_cv ? guard_sq  : guard_div;
    wire                 round_cv_out = sq_cv ? round_sq  : round_div;
    wire                 sticky_cv_out= sq_cv ? sticky_sq : sticky_div;
    wire signed [EXP_W-1:0] exp_res   = sq_cv ? exp_res_sq : exp_res_div;
    wire is_nan_cv  = exc_cv[4];
    wire is_inf_cv  = exc_cv[3];
    wire is_zero_cv = exc_cv[2];
    wire result_sub_cv = ($signed(exp_res) <= 0) & ~is_nan_cv & ~is_inf_cv & ~is_zero_cv;
    wire signed [EXP_W-1:0] denorm_amt_cv = result_sub_cv ? (EXP_W'(1) - exp_res) : '0;
    wire huge_denorm_cv = result_sub_cv & ($signed(denorm_amt_cv) >= $signed(EXP_W'(SUPER_SIG + 1)));
    wire [SH_W-1:0] dsh_cv = huge_denorm_cv ? SH_W'(SUPER_SIG) : SH_W'(denorm_amt_cv);
    localparam CONV_W = SUPER_SIG + 1 + 1 + 1 + EXP_W + 1 + INST_FRM_BITS + 5 + 1
                      + 1 + 1 + SH_W;
    wire [CONV_W-1:0] conv_in = {man_cv_out, guard_cv_out, round_cv_out, sticky_cv_out,
                                  exp_res, sgn_cv, frm_cv, exc_cv, isd_cv,
                                  result_sub_cv, huge_denorm_cv, dsh_cv};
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
    wire                     s_result_sub, s_huge_denorm;
    wire [SH_W-1:0]          s_dsh;
    assign {s_man, s_guard, s_round, s_sticky, s_exp_bits, s_sign, s_frm, s_exc, s_isd,
            s_result_sub, s_huge_denorm, s_dsh} = conv_out;
    wire signed [EXP_W-1:0] s_exp = $signed(s_exp_bits);
    wire act_d = HAS_D ? s_isd : 1'b0;    
    wire is_nan  = s_exc[4];
    wire is_inf  = s_exc[3];
    wire is_zero = s_exc[2];
    wire dz_flag = s_exc[1];
    wire nv_flag = s_exc[0];
    wire result_sub  = s_result_sub;
    wire huge_denorm = s_huge_denorm;
    wire [SH_W-1:0] dsh = s_dsh;
    wire [SUPER_SIG-1:0] below_gmsk = (dsh <= 1) ? '0 : ((SUPER_SIG'(1) << (dsh - 1)) - SUPER_SIG'(1));
    wire [SUPER_SIG-1:0] sub_man = s_man >> dsh;
    wire sub_guard  = (dsh == 0) ? s_guard : huge_denorm ? 1'b0 : s_man[dsh - 1];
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
    wire signed [EXP_W-1:0] fin_exp = result_sub ? (sub_carry ? EXP_W'(1) : '0)
                                                 : (s_exp + (norm_carry ? EXP_W'(1) : '0));
    wire [SUPER_MAN-1:0] fin_man_d = abs_rounded[SUPER_MAN-1:0];
    wire [22:0]          fin_man_s = abs_rounded[22:0];
    wire [EXP_W-1:0] act_allones = act_d ? EXP_W'(2047) : EXP_W'(255);
    wire of_flag = ($signed(fin_exp) >= $signed(act_allones)) & ~is_nan & ~is_inf;
    wire nx_flag = (sub_guard | sub_sticky) & ~is_nan & ~is_inf & ~is_zero;
    wire uf_flag = result_sub & nx_flag;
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
        if (is_nan)                    res_s = nan_s;
        else if (is_inf)               res_s = inf_s;
        else if (of_flag)              res_s = ovf_to_max ? maxnorm_s : inf_s;
        else if (is_zero | exact_zero) res_s = zero_s;
        else                           res_s = norm_s;  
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
            if (is_nan)                    res_d = nan_d;
            else if (is_inf)               res_d = inf_d;
            else if (of_flag)              res_d = ovf_to_max ? maxnorm_d : inf_d;
            else if (is_zero | exact_zero) res_d = zero_d;
            else                           res_d = norm_d;  
        end
        assign nrm_result = act_d ? FLEN'(res_d) : {{(FLEN-32){1'b1}}, res_s};
    end else begin : g_pack_s
        assign nrm_result = FLEN'(res_s);
    end
    fflags_t nrm_fflags;
    assign nrm_fflags.NV = nv_flag;
    assign nrm_fflags.DZ = dz_flag;
    assign nrm_fflags.OF = of_flag;
    assign nrm_fflags.UF = uf_flag;
    assign nrm_fflags.NX = nx_flag | of_flag | uf_flag;
    VX_pipe_register #(.DATAW (FLEN + $bits(VX_fpu_pkg::fflags_t)), .DEPTH (1)) nrm_reg (
        .clk (clk), .reset (reset), .enable (enable && valid_nrm),
        .data_in  ({nrm_result, nrm_fflags}),
        .data_out ({result,     fflags})
    );
endmodule
