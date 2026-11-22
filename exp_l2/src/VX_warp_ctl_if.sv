interface VX_warp_ctl_if import VX_gpu_pkg::*; ();
    wire wspawn_valid;
    wire tmc_valid;
    wire split_valid;
    wire sjoin_valid;
    wire bar_valid;
    wire wsync_valid;
    wire [NW_WIDTH-1:0] wid;
    tmc_t     tmc;
    wspawn_t  wspawn;
    split_t   split;
    join_t    sjoin;
    barrier_t bar;
    wire [4-1:0] warp_pending_alm_empty;
    wire lsu_sched_drained;
    wire [NW_WIDTH-1:0] dvstack_wid;
    wire [DV_STACK_SIZEW-1:0] dvstack_ptr;
    wire [BAR_ADDR_W-1:0] bar_addr;
    wire bar_phase;
    modport master (
        output wspawn_valid,
        output tmc_valid,
        output split_valid,
        output sjoin_valid,
        output bar_valid,
        output wsync_valid,
        output wid,
        output wspawn,
        output tmc,
        output split,
        output sjoin,
        output bar,
        output bar_addr,
        input  bar_phase,
        input  warp_pending_alm_empty,
        input  lsu_sched_drained,
        output dvstack_wid,
        input  dvstack_ptr
    );
    modport slave (
        input wspawn_valid,
        input tmc_valid,
        input split_valid,
        input sjoin_valid,
        input bar_valid,
        input wsync_valid,
        input wid,
        input wspawn,
        input tmc,
        input split,
        input sjoin,
        input bar,
        input  bar_addr,
        output bar_phase,
        output warp_pending_alm_empty,
        output lsu_sched_drained,
        input dvstack_wid,
        output dvstack_ptr
    );
endinterface
