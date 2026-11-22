module VX_execute import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_lsu_sched_if lsu_client_if [1],
    VX_dispatch_if    dispatch_if [NUM_EX_UNITS * 1],
    VX_commit_if     commit_if [NUM_EX_UNITS * 1],
    VX_sched_csr_if   sched_csr_if,
    VX_branch_ctl_if branch_ctl_if [1],
    VX_warp_ctl_if   warp_ctl_if,
    VX_dcr_csr_if           dcr_csr_if
);
    VX_fpu_csr_if fpu_csr_if[1]();
    VX_alu_unit #(
        .INSTANCE_ID ("")
    ) alu_unit (
        .clk            (clk),
        .reset          (reset),
        .dispatch_if    (dispatch_if[EX_ALU * 1 +: 1]),
        .commit_if      (commit_if[EX_ALU * 1 +: 1]),
        .branch_ctl_if  (branch_ctl_if)
    );
    ;
    VX_lsu_unit #(
        .INSTANCE_ID (""),
        .CORE_ID     (CORE_ID)
    ) lsu_unit (
        .clk             (clk),
        .reset           (reset),
        .dispatch_if         (dispatch_if[EX_LSU * 1 +: 1]),
        .commit_if           (commit_if[EX_LSU * 1 +: 1]),
        .per_block_client_if (lsu_client_if)
    );
    VX_fpu_unit #(
        .INSTANCE_ID ("")
    ) fpu_unit (
        .clk            (clk),
        .reset          (reset),
        .dispatch_if    (dispatch_if[EX_FPU * 1 +: 1]),
        .commit_if      (commit_if[EX_FPU * 1 +: 1]),
        .fpu_csr_if     (fpu_csr_if)
    );
    VX_sfu_unit #(
        .INSTANCE_ID (""),
        .CORE_ID (CORE_ID)
    ) sfu_unit (
        .clk            (clk),
        .reset          (reset),
        .dispatch_if    (dispatch_if[EX_SFU * 1 +: 1]),
        .commit_if      (commit_if[EX_SFU * 1 +: 1]),
        .fpu_csr_if     (fpu_csr_if),
        .sched_csr_if   (sched_csr_if),
        .warp_ctl_if    (warp_ctl_if),
        .dcr_csr_if     (dcr_csr_if)
    );
endmodule
