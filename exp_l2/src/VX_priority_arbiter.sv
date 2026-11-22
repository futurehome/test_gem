module VX_priority_arbiter #(
    parameter NUM_REQS     = 1,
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
    if (NUM_REQS == 1) begin : g_passthru
        assign grant_index  = '0;
        assign grant_onehot = requests;
        assign grant_valid  = requests[0];
    end else begin : g_encoder
        reg [NUM_REQS-1:0] prev_grant;
        always @(posedge clk) begin
            if (reset) begin
                prev_grant <= '0;
            end else if (grant_valid && grant_ready) begin
                prev_grant <= grant_onehot;
            end
        end
        wire retain_grant = (STICKY != 0) && (|(prev_grant & requests));
        wire [NUM_REQS-1:0] requests_w = retain_grant ? prev_grant : requests;
        wire grant_valid_w;
        VX_priority_encoder #(
            .N (NUM_REQS)
        ) grant_sel (
            .data_in    (requests_w),
            .index_out  (grant_index),
            .onehot_out (grant_onehot),
            .valid_out  (grant_valid_w)
        );
        assign grant_valid = (STICKY != 0) ? (| requests) : grant_valid_w;
    end
endmodule
