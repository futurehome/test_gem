module VX_gto_arbiter #(
    parameter NUM_REQS     = 1,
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
    if (NUM_REQS == 1) begin : g_passthru
        assign grant_index  = '0;
        assign grant_onehot = requests;
        assign grant_valid  = requests[0];
    end else begin : g_arbiter
        reg [NUM_REQS-1:0] prev_grant;
        always @(posedge clk) begin
            if (reset) begin
                prev_grant <= '0;
            end else if (grant_valid && grant_ready) begin
                prev_grant <= grant_onehot;
            end
        end
        wire retain_grant = |(prev_grant & requests);
        wire grant_fire = grant_valid && grant_ready;
        reg [NUM_REQS-1:0] rank_matrix [NUM_REQS];
        wire [NUM_REQS-1:0] outranks [NUM_REQS];
        for (genvar i = 0; i < NUM_REQS; ++i) begin : g_outranks
            for (genvar j = 0; j < NUM_REQS; ++j) begin : g_col
                assign outranks[i][j] = (i < j) ? rank_matrix[i][j]
                                      : (i > j) ? ~rank_matrix[j][i]
                                      :           1'b0;
            end
        end
        wire [NUM_REQS-1:0] oldest_onehot;
        for (genvar i = 0; i < NUM_REQS; ++i) begin : g_oldest
            wire [NUM_REQS-1:0] dominates;
            for (genvar j = 0; j < NUM_REQS; ++j) begin : g_dom
                assign dominates[j] = (i == j) ? 1'b1 : (outranks[i][j] | ~requests[j]);
            end
            assign oldest_onehot[i] = requests[i] && (&dominates);
        end
        integer mr, mc;
        always @(posedge clk) begin
            if (reset) begin
                for (mr = 0; mr < NUM_REQS; mr = mr + 1)
                    for (mc = 0; mc < NUM_REQS; mc = mc + 1)
                        if (mr < mc) rank_matrix[mr][mc] <= 1'b1;  
            end else if (grant_fire) begin
                for (mr = 0; mr < NUM_REQS; mr = mr + 1)
                    for (mc = 0; mc < NUM_REQS; mc = mc + 1)
                        if (mr < mc) begin
                            if      (grant_onehot[mr]) rank_matrix[mr][mc] <= 1'b0;  
                            else if (grant_onehot[mc]) rank_matrix[mr][mc] <= 1'b1;  
                        end
            end
        end
        assign grant_valid  = |requests;
        assign grant_onehot = retain_grant ? prev_grant : oldest_onehot;
        for (genvar k = 0; k < LOG_NUM_REQS; ++k) begin : g_grant_index
            wire [NUM_REQS-1:0] kbits;
            for (genvar i = 0; i < NUM_REQS; ++i) begin : g_kbit
                assign kbits[i] = (((i >> k) & 1) != 0) ? grant_onehot[i] : 1'b0;
            end
            assign grant_index[k] = |kbits;
        end
    end
endmodule
