module VX_fp_classifier import VX_fpu_pkg::*; #(
    parameter MAN_BITS = 23,
    parameter EXP_BITS = 8
) (
    input  [EXP_BITS-1:0] exp_i,
    input  [MAN_BITS-1:0] man_i,
    output fclass_t       clss_o
);
    wire exp_zero     = ~|exp_i;
    wire exp_ones     = &exp_i;
    wire man_non_zero = |man_i;
    wire man_zero     = ~man_non_zero;
    wire is_normal    = ~exp_zero && ~exp_ones;
    wire is_zero      = exp_zero && man_zero;
    wire is_subnormal = exp_zero && man_non_zero;
    wire is_inf       = exp_ones && man_zero;
    wire is_nan       = exp_ones && man_non_zero;
    wire is_signaling = is_nan && ~man_i[MAN_BITS-1];
    wire is_quiet     = is_nan && ~is_signaling;
    assign clss_o.is_normal    = is_normal;
    assign clss_o.is_zero      = is_zero;
    assign clss_o.is_subnormal = is_subnormal;
    assign clss_o.is_inf       = is_inf;
    assign clss_o.is_nan       = is_nan;
    assign clss_o.is_quiet     = is_quiet;
    assign clss_o.is_signaling = is_signaling;
endmodule
