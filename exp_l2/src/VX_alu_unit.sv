module VX_alu_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_dispatch_if    dispatch_if [1],
    VX_commit_if     commit_if [1],
    VX_branch_ctl_if branch_ctl_if [1]
);
    localparam BLOCK_SIZE   = 1;
    localparam NUM_LANES    = 4;
    localparam PARTIAL_BW   = (BLOCK_SIZE != 1) || (NUM_LANES != 4);
    localparam PE_COUNT     = 1 + 1;
    localparam PE_SEL_BITS  = $clog2(PE_COUNT);
    localparam PE_IDX_INT   = 0;
    localparam PE_IDX_MDV   = PE_IDX_INT + 1;
    VX_execute_if #(
        .data_t (alu_execute_t)
    ) per_block_execute_if[BLOCK_SIZE]();
    VX_result_if #(
        .data_t (alu_result_t)
    ) per_block_result_if[BLOCK_SIZE]();
    VX_lane_dispatch #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (PARTIAL_BW ? 3 : 0)
    ) lane_dispatch (
        .clk        (clk),
        .reset      (reset),
        .dispatch_if(dispatch_if),
        .execute_if (per_block_execute_if)
    );
    for (genvar block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin : g_blocks
        VX_execute_if #(
            .data_t (alu_execute_t)
        ) pe_execute_if[PE_COUNT]();
        VX_result_if#(
            .data_t (alu_result_t)
        ) pe_result_if[PE_COUNT]();
        reg [(((PE_SEL_BITS) > 0) ? (PE_SEL_BITS) : 1)-1:0] pe_select;
        always @(*) begin
            pe_select = PE_IDX_INT;
            if (1 && (per_block_execute_if[block_idx].data.op_args.alu.xtype == ALU_TYPE_MULDIV))
                pe_select = PE_IDX_MDV;
        end
        VX_pe_switch #(
            .PE_COUNT    (PE_COUNT),
            .NUM_LANES   (NUM_LANES),
            .ARBITER     ("R"),
            .REQ_OUT_BUF (0),
            .RSP_OUT_BUF (PARTIAL_BW ? 1 : 3)
        ) pe_switch (
            .clk            (clk),
            .reset          (reset),
            .pe_sel         (pe_select),
            .execute_in_if  (per_block_execute_if[block_idx]),
            .result_out_if  (per_block_result_if[block_idx]),
            .execute_out_if (pe_execute_if),
            .result_in_if   (pe_result_if)
        );
        VX_alu_int #(
            .INSTANCE_ID (""),
            .BLOCK_IDX (block_idx),
            .NUM_LANES (NUM_LANES)
        ) alu_int (
            .clk        (clk),
            .reset      (reset),
            .execute_if (pe_execute_if[PE_IDX_INT]),
            .branch_ctl_if (branch_ctl_if[block_idx]),
            .result_if  (pe_result_if[PE_IDX_INT])
        );
        VX_alu_muldiv #(
            .INSTANCE_ID (""),
            .NUM_LANES (NUM_LANES)
        ) muldiv_unit (
            .clk        (clk),
            .reset      (reset),
            .execute_if (pe_execute_if[PE_IDX_MDV]),
            .result_if  (pe_result_if[PE_IDX_MDV])
        );
    end
    VX_lane_gather #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (PARTIAL_BW ? 3 : 0)
    ) lane_gather (
        .clk       (clk),
        .reset     (reset),
        .result_if (per_block_result_if),
        .commit_if (commit_if)
    );
endmodule
