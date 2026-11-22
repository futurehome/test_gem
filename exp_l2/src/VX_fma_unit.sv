module VX_fma_unit import VX_gpu_pkg::*, VX_fpu_pkg::*; #(
    parameter LATENCY  = 6,
    parameter MAN_BITS = 23,   
    parameter EXP_BITS = 8,    
    parameter USE_DSP  = 0,
    parameter SUBNORM_ENABLE = 1,
    parameter EXCEPT_ENABLE  = 1
) (
    input  wire clk,
    input  wire reset,
    input  wire enable,
    input  wire mask,
    input  wire [INST_FPU_BITS-1:0] op_type,
    input  wire [INST_FMT_BITS-1:0] fmt,
    input  wire [INST_FRM_BITS-1:0] frm,
    input  wire [MAN_BITS+EXP_BITS:0] dataa,
    input  wire [MAN_BITS+EXP_BITS:0] datab,
    input  wire [MAN_BITS+EXP_BITS:0] datac,
    output wire [MAN_BITS+EXP_BITS:0] result,
    output wire [$bits(VX_fpu_pkg::fflags_t)-1:0]  fflags
);
    localparam VENDOR_OK = 0;
    localparam IS_F32 = (MAN_BITS == 23) && (EXP_BITS == 8);
    localparam USE_VENDOR_IP = (USE_DSP != 0) && (SUBNORM_ENABLE == 0) && IS_F32 && (VENDOR_OK != 0);
    if (USE_VENDOR_IP) begin : g_vendor
        wire is_madd = op_type[1];
        wire is_neg  = op_type[0];
        wire is_sub  = fmt[1];
        reg [31:0] a32, b32, c32;
        always @(*) begin
            if (is_madd) begin
                a32 = {is_neg ^ dataa[31], dataa[0 +: 31]};
                b32 = datab[31:0];
                c32 = {(is_neg ^ is_sub) ^ datac[31], datac[0 +: 31]};
            end else begin
                if (is_neg) begin  
                    a32 = dataa[31:0];
                    b32 = datab[31:0];
                    c32 = 32'h80000000;
                end else begin  
                    a32 = dataa[31:0];
                    b32 = 32'h3f800000;  
                    c32 = {is_sub ^ datab[31], datab[0 +: 31]};
                end
            end
        end
        wire [2:0] tuser;
        xil_fma fma (
            .aclk                (clk),
            .aclken              (enable),
            .s_axis_a_tvalid     (1'b1),
            .s_axis_a_tdata      (a32),
            .s_axis_b_tvalid     (1'b1),
            .s_axis_b_tdata      (b32),
            .s_axis_c_tvalid     (1'b1),
            .s_axis_c_tdata      (c32),
            . m_axis_result_tvalid (),
            .m_axis_result_tdata (result),
            .m_axis_result_tuser (tuser)
        );
        assign fflags = EXCEPT_ENABLE ? {tuser[2], 1'b0, tuser[1], tuser[0], 1'b0} : '0;
    end else begin : g_rtl
        VX_fma_unit_rtl #(
            .LATENCY        (LATENCY),
            .MAN_BITS       (MAN_BITS),
            .EXP_BITS       (EXP_BITS),
            .USE_DSP        (USE_DSP),
            .SUBNORM_ENABLE   (SUBNORM_ENABLE),
            .EXCEPT_ENABLE  (EXCEPT_ENABLE)
        ) core (
            .clk     (clk),
            .reset   (reset),
            .enable  (enable),
            .mask    (mask),
            .op_type (op_type),
            .fmt     (fmt),
            .frm     (frm),
            .dataa   (dataa),
            .datab   (datab),
            .datac   (datac),
            .result  (result),
            .fflags  (fflags)
        );
    end
endmodule
