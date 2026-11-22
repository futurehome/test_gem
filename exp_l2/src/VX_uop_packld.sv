module VX_uop_packld import VX_gpu_pkg::*; (
    input clk,
    input reset,
    input  ibuffer_t ibuf_in,
    output ibuffer_t ibuf_out,
    input wire start,
    input wire advance,
    input wire [UOP_CTR_W-1:0] uop_idx,
    output wire [UOP_CTR_W-1:0] uop_count
);
    wire is_packlh = (ibuf_in.op_args.lsu.pack == 2'b10);
    assign uop_count = is_packlh ? UOP_CTR_W'(2) : UOP_CTR_W'(4);
    wire [1:0] idx2 = uop_idx[1:0];
    wire [XLENB_W-1:0] byte_size = is_packlh ? '1 : '0;
    wire [XLENB_W-1:0] byte_off  = is_packlh ? XLENB_W'({idx2[0], 1'b0}) : XLENB_W'(idx2);
    ibuffer_t ibuf_r;
    always_comb begin
        ibuf_r = ibuf_in;
        ibuf_r.op_args.lsu.offset = {10'd0, idx2};
        ibuf_r.bytesel = {byte_size, byte_off};
    end
    assign ibuf_out = ibuf_r;
endmodule
