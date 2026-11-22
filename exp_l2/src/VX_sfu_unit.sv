module VX_sfu_unit import VX_gpu_pkg::*;
#(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_dispatch_if    dispatch_if [1],
    VX_fpu_csr_if     fpu_csr_if [1],
    VX_sched_csr_if   sched_csr_if,
    VX_dcr_csr_if           dcr_csr_if,
    VX_commit_if     commit_if [1],
    VX_warp_ctl_if   warp_ctl_if
);
    localparam BLOCK_SIZE   = 1;
    localparam NUM_LANES    = 4;
    localparam PE_COUNT     = 2 + 0 + 0 + 0 + 0 + 0 + 0;
    localparam PE_SEL_BITS  = $clog2(PE_COUNT);
    localparam PE_IDX_WCTL  = 0;
    localparam PE_IDX_CSRS  = 1;
    VX_execute_if #(
        .data_t (sfu_execute_t)
    ) per_block_execute_if[BLOCK_SIZE]();
    VX_result_if #(
        .data_t (sfu_result_t)
    ) per_block_result_if[BLOCK_SIZE]();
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
    VX_execute_if #(
        .data_t (sfu_execute_t)
    ) pe_execute_if[PE_COUNT]();
    VX_result_if#(
        .data_t (sfu_result_t)
    ) pe_result_if[PE_COUNT]();
    reg [PE_SEL_BITS-1:0] pe_select;
    always @(*) begin
        pe_select = PE_SEL_BITS'(PE_IDX_WCTL);
        if (inst_sfu_is_csr(per_block_execute_if[0].data.op_type)) begin
            pe_select = PE_SEL_BITS'(PE_IDX_CSRS);
        end
    end
    VX_pe_switch #(
        .PE_COUNT   (PE_COUNT),
        .NUM_LANES  (NUM_LANES),
        .ARBITER    ("R"),
        .REQ_OUT_BUF(0),
        .RSP_OUT_BUF(3)
    ) pe_switch (
        .clk        (clk),
        .reset      (reset),
        .pe_sel     (pe_select),
        .execute_in_if (per_block_execute_if[0]),
        .result_out_if (per_block_result_if[0]),
        .execute_out_if (pe_execute_if),
        .result_in_if (pe_result_if)
    );
    VX_txbar_bus_if txbar_bus_if();
    VX_wctl_unit #(
        .INSTANCE_ID (""),
        .NUM_LANES (NUM_LANES)
    ) wctl_unit (
        .clk        (clk),
        .reset      (reset),
        .execute_if (pe_execute_if[PE_IDX_WCTL]),
        .warp_ctl_if(warp_ctl_if),
        .txbar_bus_if(txbar_bus_if),
        .result_if  (pe_result_if[PE_IDX_WCTL])
    );
    VX_csr_unit #(
        .INSTANCE_ID (""),
        .CORE_ID   (CORE_ID),
        .NUM_LANES (NUM_LANES)
    ) csr_unit (
        .clk            (clk),
        .reset          (reset),
        .execute_if     (pe_execute_if[PE_IDX_CSRS]),
        .fpu_csr_if     (fpu_csr_if),
        .sched_csr_if   (sched_csr_if),
        .result_if      (pe_result_if[PE_IDX_CSRS]),
        .dcr_csr_if     (dcr_csr_if)
    );
    assign txbar_bus_if.valid = 1'b0;
    assign txbar_bus_if.data = 'x;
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
