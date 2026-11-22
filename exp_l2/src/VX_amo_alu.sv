module VX_amo_alu import VX_gpu_pkg::*; #(
    parameter DATA_WIDTH  = 64,
    parameter ARITH_WIDTH = DATA_WIDTH
) (
    input  amo_op_e     op,
    input  wire         is_unsigned,  
    input  wire [1:0]   width,         
    input  wire [63:0]  old_word,
    input  wire [63:0]  rhs,
    input  wire [63:0]  cmp,          
    output wire [63:0]  new_word,
    output wire [63:0]  ret_word
);
    localparam AW  = DATA_WIDTH;
    localparam ARW = (ARITH_WIDTH < AW) ? ARITH_WIDTH : AW;
    wire is_w = (AW > 32) ? (width == 2'd2) : 1'b1;
    wire arith_w = (ARW > 32) ? is_w : 1'b1;
    if (AW <= 32) begin : g_w_only
    end
    if (AW < 64) begin : g_hi_unused
    end
    wire [AW-1:0] a = old_word[AW-1:0];
    wire [AW-1:0] b = rhs[AW-1:0];
    wire [ARW-1:0] a_v = a[ARW-1:0];
    wire [ARW-1:0] b_v = b[ARW-1:0];
    wire [ARW-1:0] a_u = arith_w ? {{(ARW-32){1'b0}},  a_v[31:0]} : a_v;
    wire [ARW-1:0] b_u = arith_w ? {{(ARW-32){1'b0}},  b_v[31:0]} : b_v;
    wire signed [ARW-1:0] a_s = arith_w ? {{(ARW-32){a_v[31]}}, a_v[31:0]} : a_v;
    wire signed [ARW-1:0] b_s = arith_w ? {{(ARW-32){b_v[31]}}, b_v[31:0]} : b_v;
    reg [ARW-1:0] arith_res;
    always @(*) begin
        case (op)
            AMO_OP_LR:    arith_res = a_u;
            AMO_OP_SC:    arith_res = b_u;
            AMO_OP_SWAP:  arith_res = b_u;
            AMO_OP_ADD:   arith_res = a_u + b_u;
            AMO_OP_AND:   arith_res = a_u & b_u;
            AMO_OP_OR:    arith_res = a_u | b_u;
            AMO_OP_XOR:   arith_res = a_u ^ b_u;
            AMO_OP_MIN:   arith_res = is_unsigned ? ((a_u < b_u) ? a_u : b_u)
                                                  : ((a_s < b_s) ? a_s : b_s);
            AMO_OP_MAX:   arith_res = is_unsigned ? ((a_u > b_u) ? a_u : b_u)
                                                  : ((a_s > b_s) ? a_s : b_s);
            default:      arith_res = a_u;
        endcase
        if (arith_w) arith_res = {{(ARW-32){1'b0}}, arith_res[31:0]};
    end
    if (ARW < AW) begin : g_arith_hi_unused
    end
    wire [AW-1:0] res = AW'(arith_res);
    assign new_word = 64'(res);
    assign ret_word = 64'(is_w ? {{(AW-32){1'b0}}, a[31:0]} : a);
endmodule
