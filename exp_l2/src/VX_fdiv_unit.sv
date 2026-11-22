module VX_fdiv_unit import VX_gpu_pkg::*, VX_fpu_pkg::*; #(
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
    input  wire [FLEN-1:0] datab,    
    output wire [FLEN-1:0] result,
    output wire [$bits(VX_fpu_pkg::fflags_t)-1:0] fflags
);
    localparam VENDOR_OK = 0;
    localparam IS_F32 = (FLEN == 32);
    localparam USE_VENDOR_IP = (USE_DSP != 0) && (SUBNORM_ENABLE == 0) && IS_F32 && (VENDOR_OK != 0);
    if (USE_VENDOR_IP) begin : g_vendor
        wire [3:0] tuser;
        xil_fdiv fdiv (
            .aclk                (clk),
            .aclken              (enable),
            .s_axis_a_tvalid     (1'b1),
            .s_axis_a_tdata      (dataa),
            .s_axis_b_tvalid     (1'b1),
            .s_axis_b_tdata      (datab),
            . m_axis_result_tvalid (),
            .m_axis_result_tdata (result),
            .m_axis_result_tuser (tuser)
        );
        assign fflags = EXCEPT_ENABLE ? {tuser[2], tuser[3], tuser[1], tuser[0], 1'b0} : '0;
    end else begin : g_rtl
        VX_fdiv_unit_rtl #(
            .LATENCY       (LATENCY),
            .FLEN          (FLEN),
            .USE_DSP       (USE_DSP),
            .SUBNORM_ENABLE  (SUBNORM_ENABLE),
            .EXCEPT_ENABLE (EXCEPT_ENABLE)
        ) core (
            .clk     (clk),
            .reset   (reset),
            .enable  (enable),
            .mask    (mask),
            .fmt     (fmt),
            .frm     (frm),
            .dataa   (dataa),
            .datab   (datab),
            .result  (result),
            .fflags  (fflags)
        );
    end
endmodule
