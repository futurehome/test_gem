module VX_fanout_buffer #(
    parameter N          = 1,
    parameter MAX_FANOUT = 8
) (
    input wire          data_in,
    output wire [N-1:0] data_out
);
    if (MAX_FANOUT != 0 && N > (MAX_FANOUT + MAX_FANOUT/2)) begin : g_split
        localparam F = (((MAX_FANOUT) > 0) ? (MAX_FANOUT) : 1);
        localparam R = (N + F - 1) / F;
         wire [R-1:0] buf_r;
        for (genvar i = 0; i < R; ++i) begin : g_buf
            assign buf_r[i] = data_in;
        end
        for (genvar i = 0; i < N; ++i) begin : g_out
            assign data_out[i] = buf_r[i / F];
        end
    end else begin : g_passthru
        assign data_out = {N{data_in}};
    end
endmodule
