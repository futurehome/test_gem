module VX_edge_trigger #(
    parameter POS  = 0,
    parameter INIT = 0
) (
    input wire  clk,
    input wire  reset,
    input wire  data_in,
    output wire data_out
);
    reg prev;
    always @(posedge clk) begin
        if (reset) begin
            prev <= INIT;
        end else begin
            prev <= data_in;
        end
    end
    if (POS != 0) begin : g_pos
        assign data_out = data_in & ~prev;
    end else begin : g_neg
        assign data_out = ~data_in & prev;
    end
endmodule
