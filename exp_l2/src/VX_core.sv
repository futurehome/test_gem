module VX_core import VX_gpu_pkg::*, VX_tlb_pkg::*; #(
    parameter CORE_ID = 0,
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_dcr_bus_if     dcr_bus_if,
    VX_mem_bus_if    dcache_bus_if [DCACHE_NUM_REQS],
    VX_mem_bus_if    icache_bus_if,
    VX_kmu_bus_if     kmu_bus_if,
    VX_gbar_bus_if   gbar_bus_if,
    output wire             busy
);
    VX_schedule_if      schedule_if();
    VX_fetch_if         fetch_if();
    VX_decode_if        decode_if();
    VX_sched_csr_if     sched_csr_if();
    VX_decode_sched_if  decode_sched_if();
    VX_issue_sched_if   issue_sched_if[1]();
    VX_commit_sched_if  commit_sched_if();
    VX_branch_ctl_if    branch_ctl_if[1]();
    VX_warp_ctl_if      warp_ctl_if();
    VX_dispatch_if      dispatch_if[NUM_EX_UNITS * 1]();
    VX_commit_if        commit_if[NUM_EX_UNITS * 1]();
    VX_writeback_if     writeback_if[1]();
    VX_lsu_mem_if #(
        .NUM_LANES (4),
        .DATA_SIZE (LSU_WORD_SIZE),
        .TAG_WIDTH (LSU_TAG_WIDTH)
    ) lsu_mem_if[1]();
    VX_lsu_sched_if lsu_client_if [1]();
    wire [1-1:0] lsu_sched_empty;
    VX_mem_bus_if #(
        .DATA_SIZE (DCACHE_WORD_SIZE),
        .TAG_WIDTH (DCACHE_TAG_WIDTH_BASE)
    ) mmu_dcache_if[DCACHE_NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (ICACHE_WORD_SIZE),
        .TAG_WIDTH (ICACHE_FETCH_TAG_WIDTH)
    ) fetch_icache_if[1]();
    VX_mem_bus_if #(
        .DATA_SIZE (ICACHE_WORD_SIZE),
        .TAG_WIDTH (ICACHE_TAG_WIDTH_BASE)
    ) mmu_icache_if[1]();
    VX_dcr_csr_if dcr_csr_if();
    VX_dcr_flush_if dcr_flush_if();
    VX_dcr_flush_if dcr_flush_dcache_if();
    VX_dcr_flush_if dcr_flush_icache_if();
    wire mem_unit_empty;
    wire store_drained = (&lsu_sched_empty) && mem_unit_empty;
    assign dcr_flush_dcache_if.req = dcr_flush_if.req && store_drained;
    assign dcr_flush_icache_if.req = dcr_flush_if.req && dcr_flush_dcache_if.done;
    assign dcr_flush_if.done = dcr_flush_dcache_if.done & dcr_flush_icache_if.done;
    VX_dcr_data #(
        .INSTANCE_ID (""),
        .CORE_ID (CORE_ID)
    ) dcr_data (
        .clk        (clk),
        .reset      (reset),
        .dcr_bus_if (dcr_bus_if),
        .dcr_csr_if (dcr_csr_if),
        .dcr_flush_if(dcr_flush_if)
    );
    ;
    wire sched_busy;
    VX_scheduler #(
        .INSTANCE_ID (""),
        .CORE_ID (CORE_ID)
    ) scheduler (
        .clk            (clk),
        .reset          (reset),
        .warp_ctl_if    (warp_ctl_if),
        .branch_ctl_if  (branch_ctl_if),
        .decode_sched_if(decode_sched_if),
        .issue_sched_if (issue_sched_if),
        .commit_sched_if(commit_sched_if),
        .kmu_bus_if     (kmu_bus_if),
        .schedule_if    (schedule_if),
        .sched_csr_if   (sched_csr_if),
        .gbar_bus_if    (gbar_bus_if),
        .busy           (sched_busy)
    );
    VX_fetch #(
        .INSTANCE_ID ("")
    ) fetch (
        .clk            (clk),
        .reset          (reset),
        .icache_bus_if  (fetch_icache_if[0]),
        .schedule_if    (schedule_if),
        .fetch_if       (fetch_if)
    );
    VX_dcr_flush #(
        .WORD_SIZE (ICACHE_WORD_SIZE),
        .TAG_WIDTH (ICACHE_FETCH_TAG_WIDTH),
        .REQ_OUT_BUF (3)  
    ) icache_dcr_flush (
        .clk          (clk),
        .reset        (reset),
        .dcr_flush_if (dcr_flush_icache_if),
        .core_bus_if  (fetch_icache_if[0]),
        .cache_bus_if (mmu_icache_if[0])
    );
    VX_decode #(
        .INSTANCE_ID ("")
    ) decode (
        .clk            (clk),
        .reset          (reset),
        .fetch_if       (fetch_if),
        .decode_if      (decode_if),
        .decode_sched_if(decode_sched_if)
    );
    VX_issue #(
        .INSTANCE_ID ("")
    ) issue (
        .clk            (clk),
        .reset          (reset),
        .decode_if      (decode_if),
        .writeback_if   (writeback_if),
        .dispatch_if    (dispatch_if),
        .issue_sched_if (issue_sched_if)
    );
    VX_execute #(
        .INSTANCE_ID (""),
        .CORE_ID (CORE_ID)
    ) execute (
        .clk            (clk),
        .reset          (reset),
        .lsu_client_if  (lsu_client_if),
        .dispatch_if    (dispatch_if),
        .commit_if      (commit_if),
        .sched_csr_if   (sched_csr_if),
        .dcr_csr_if     (dcr_csr_if),
        .warp_ctl_if    (warp_ctl_if),
        .branch_ctl_if  (branch_ctl_if)
    );
    VX_commit #(
        .INSTANCE_ID ("")
    ) commit (
        .clk            (clk),
        .reset          (reset),
        .commit_if      (commit_if),
        .writeback_if   (writeback_if),
        .commit_sched_if(commit_sched_if)
    );
    localparam LSU_SCHED_NUM_CLIENTS = 1;
    for (genvar block_idx = 0; block_idx < 1; ++block_idx) begin : g_lsu_scheduler
        VX_lsu_sched_if sched_client_if [LSU_SCHED_NUM_CLIENTS]();
        assign sched_client_if[0].req_valid    = lsu_client_if[block_idx].req_valid;
        assign sched_client_if[0].req_data     = lsu_client_if[block_idx].req_data;
        assign lsu_client_if[block_idx].req_ready  = sched_client_if[0].req_ready;
        assign lsu_client_if[block_idx].rsp_valid  = sched_client_if[0].rsp_valid;
        assign lsu_client_if[block_idx].rsp_data   = sched_client_if[0].rsp_data;
        assign sched_client_if[0].rsp_ready    = lsu_client_if[block_idx].rsp_ready;
        VX_lsu_scheduler #(
            .INSTANCE_ID    (""),
            .NUM_CLIENTS    (LSU_SCHED_NUM_CLIENTS),
            .NUM_LANES      (4),
            .CORE_QUEUE_SIZE(4),
            .MEM_QUEUE_SIZE (LSU_QUEUE_OUT_SIZE),
            .PENDING_SIZE   (8)
        ) lsu_scheduler (
            .clk        (clk),
            .reset      (reset),
            .client_if  (sched_client_if),
            .empty      (lsu_sched_empty[block_idx]),
            .lsu_mem_if (lsu_mem_if[block_idx])
        );
    end
    VX_mem_unit #(
        .INSTANCE_ID (INSTANCE_ID)
    ) mem_unit (
        .clk           (clk),
        .reset         (reset),
        .empty         (mem_unit_empty),
        .lsu_mem_if    (lsu_mem_if),
        .dcr_flush_if  (dcr_flush_dcache_if),
        .dcache_bus_if (mmu_dcache_if)
    );
    for (genvar i = 0; i < DCACHE_NUM_REQS; ++i) begin : g_dcache_passthru
    assign dcache_bus_if[i].req_valid  = mmu_dcache_if[i].req_valid; 
    assign dcache_bus_if[i].req_data   = mmu_dcache_if[i].req_data; 
    assign mmu_dcache_if[i].req_ready  = dcache_bus_if[i].req_ready; 
    assign mmu_dcache_if[i].rsp_valid  = dcache_bus_if[i].rsp_valid; 
    assign mmu_dcache_if[i].rsp_data   = dcache_bus_if[i].rsp_data; 
    assign dcache_bus_if[i].rsp_ready  = mmu_dcache_if[i].rsp_ready;
    end
    assign icache_bus_if.req_valid  = mmu_icache_if[0].req_valid; 
    assign icache_bus_if.req_data   = mmu_icache_if[0].req_data; 
    assign mmu_icache_if[0].req_ready  = icache_bus_if.req_ready; 
    assign mmu_icache_if[0].rsp_valid  = icache_bus_if.rsp_valid; 
    assign mmu_icache_if[0].rsp_data   = icache_bus_if.rsp_data; 
    assign icache_bus_if.rsp_ready  = mmu_icache_if[0].rsp_ready;
    wire mmu_empty = 1'b1;
    assign busy = sched_busy || ~(&lsu_sched_empty) || ~mem_unit_empty || ~mmu_empty;
    assign warp_ctl_if.lsu_sched_drained = (&lsu_sched_empty) && mmu_empty;
endmodule
