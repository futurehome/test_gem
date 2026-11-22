module VX_demux #(
    parameter DATAW = 1,
    parameter N = 0,
    parameter MODEL = 0,
    parameter LN = (((N) > 1) ? $clog2(N) : 1)
) (
    input wire [LN-1:0] sel_in,
    input wire [DATAW-1:0] data_in,
    output wire [N-1:0][DATAW-1:0] data_out
);
    if (N > 1) begin : g_demux
        logic [N-1:0][DATAW-1:0] shift;
        if (MODEL == 1) begin : g_model1
            always @(*) begin
                shift = '0;
                shift[sel_in] = {DATAW{1'b1}};
            end
        end else begin : g_model0
            assign shift = ((N*DATAW)'({DATAW{1'b1}})) << (sel_in * DATAW);
        end
        assign data_out = {N{data_in}} & shift;
    end else begin : g_passthru
        assign data_out = data_in;
    end
endmodule
