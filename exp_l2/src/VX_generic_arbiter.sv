module VX_generic_arbiter #(
    parameter NUM_REQS     = 1,
    parameter string TYPE = "P",  
    parameter STICKY       = 0,    
    parameter LOG_NUM_REQS = (((NUM_REQS) > 1) ? $clog2(NUM_REQS) : 1)
) (
    input  wire                     clk,
    input  wire                     reset,
    input  wire [NUM_REQS-1:0]      requests,
    output wire [LOG_NUM_REQS-1:0]  grant_index,
    output wire [NUM_REQS-1:0]      grant_onehot,
    output wire                     grant_valid,
    input  wire                     grant_ready
);
    if (TYPE == "P") begin : g_priority
        VX_priority_arbiter #(
            .NUM_REQS (NUM_REQS),
            .STICKY   (STICKY)
        ) priority_arbiter (
            .clk          (clk),
            .reset        (reset),
            .requests     (requests),
            .grant_valid  (grant_valid),
            .grant_index  (grant_index),
            .grant_onehot (grant_onehot),
            .grant_ready  (grant_ready)
        );
    end else if (TYPE == "R") begin : g_round_robin
        VX_rr_arbiter #(
            .NUM_REQS (NUM_REQS),
            .STICKY   (STICKY)
        ) rr_arbiter (
            .clk          (clk),
            .reset        (reset),
            .requests     (requests),
            .grant_valid  (grant_valid),
            .grant_index  (grant_index),
            .grant_onehot (grant_onehot),
            .grant_ready  (grant_ready)
        );
    end else if (TYPE == "M") begin : g_matrix
        VX_matrix_arbiter #(
            .NUM_REQS (NUM_REQS),
            .STICKY   (STICKY)
        ) matrix_arbiter (
            .clk          (clk),
            .reset        (reset),
            .requests     (requests),
            .grant_valid  (grant_valid),
            .grant_index  (grant_index),
            .grant_onehot (grant_onehot),
            .grant_ready  (grant_ready)
        );
    end else if (TYPE == "C") begin : g_cyclic
        VX_cyclic_arbiter #(
            .NUM_REQS (NUM_REQS),
            .STICKY   (STICKY)
        ) cyclic_arbiter (
            .clk          (clk),
            .reset        (reset),
            .requests     (requests),
            .grant_valid  (grant_valid),
            .grant_index  (grant_index),
            .grant_onehot (grant_onehot),
            .grant_ready  (grant_ready)
        );
    end else if (TYPE == "G") begin : g_gto
        VX_gto_arbiter #(
            .NUM_REQS (NUM_REQS)
        ) gto_arbiter (
            .clk          (clk),
            .reset        (reset),
            .requests     (requests),
            .grant_valid  (grant_valid),
            .grant_index  (grant_index),
            .grant_onehot (grant_onehot),
            .grant_ready  (grant_ready)
        );
    end
endmodule
