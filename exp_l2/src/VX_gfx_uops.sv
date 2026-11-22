module VX_gfx_uops import VX_gpu_pkg::*; (
    input clk,
    input reset,
    input  ibuffer_t ibuf_in,
    output ibuffer_t ibuf_out,
    input wire start,
    input wire advance,
    input wire [UOP_CTR_W-1:0] uop_idx,
    output wire [UOP_CTR_W-1:0] uop_count
);
    wire                 is_export    = 1'b0;
    wire [UOP_CTR_W-1:0] export_count = '0;
    assign uop_count = export_count;
    ibuffer_t ibuf_r;
    always_comb begin
        ibuf_r = ibuf_in;
        begin
        end
    end
    assign ibuf_out = ibuf_r;
endmodule
