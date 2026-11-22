module VX_bits_concat #(
    parameter L = 1,
    parameter R = 1
) (
    input wire [(((L) > 0) ? (L) : 1)-1:0] left_in,
    input wire [(((R) > 0) ? (R) : 1)-1:0] right_in,
    output wire [(L+R)-1:0] data_out
);
    if (L == 0) begin : g_right_only
        assign data_out = right_in;
    end else if (R == 0) begin : g_left_only
        assign data_out = left_in;
    end else begin : g_concat
        assign data_out = {left_in, right_in};
    end
endmodule
