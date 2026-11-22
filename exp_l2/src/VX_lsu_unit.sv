module VX_lsu_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_dispatch_if    dispatch_if [1],
    VX_commit_if     commit_if [1],
    VX_lsu_sched_if per_block_client_if [1]
);
    localparam BLOCK_SIZE = 1;
    localparam NUM_LANES  = 4;
    ;
    VX_execute_if #(
        .data_t (lsu_execute_t)
    ) per_block_execute_if[BLOCK_SIZE]();
    VX_lane_dispatch #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (3)
    ) lane_dispatch (
        .clk        (clk),
        .reset      (reset),
        .dispatch_if(dispatch_if),
        .execute_if (per_block_execute_if)
    );
    VX_result_if #(
        .data_t (lsu_result_t)
    ) per_block_result_if[BLOCK_SIZE]();
    for (genvar block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin : g_blocks
        VX_lsu_slice #(
            .INSTANCE_ID (""),
            .CORE_ID     (CORE_ID)
        ) lsu_slice(
            .clk              (clk),
            .reset            (reset),
            .execute_if       (per_block_execute_if[block_idx]),
            .result_if        (per_block_result_if[block_idx]),
            .client_if        (per_block_client_if[block_idx])
        );
    end
    VX_lane_gather #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (3)
    ) lane_gather (
        .clk       (clk),
        .reset     (reset),
        .result_if (per_block_result_if),
        .commit_if (commit_if)
    );
endmodule
