interface VX_sched_csr_if import VX_gpu_pkg::*; ();
    wire [PERF_CTR_BITS-1:0]        cycles;
    wire [PERF_CTR_BITS-1:0]        instret;
    wire [4-1:0]    active_warps;
    wire [4-1:0][4-1:0] thread_masks;
    logic [NW_WIDTH-1:0]            csr_rd_wid;
    logic [NCTA_WIDTH-1:0]          csr_rd_cta_id;
    logic [32-1:0] mscratch;
    cta_csrs_t                      cta_csrs;
    cta_lane_t [4-1:0] cta_lane;
    logic                           csr_wr_valid;
    logic [NW_WIDTH-1:0]            csr_wr_wid;
    logic [32-1:0]     csr_wr_data;
    logic [32-1:0]               csr_mstatus;
    logic [32-1:0]               csr_mtvec;
    logic [32-1:0]               csr_mepc;
    logic [32-1:0]               csr_mcause;
    logic [32-1:0]               csr_mtval;
    logic [NUM_TRAP_CSRS-1:0]       trap_csr_wr_valid;
    logic [32-1:0]               trap_csr_wr_data;
    modport master (
        output cycles,
        output instret,
        output active_warps,
        output thread_masks,
        output mscratch,
        output cta_csrs,
        output cta_lane,
        output csr_mstatus,
        output csr_mtvec,
        output csr_mepc,
        output csr_mcause,
        output csr_mtval,
        input  csr_rd_wid,
        input  csr_rd_cta_id,
        input  csr_wr_valid,
        input  csr_wr_wid,
        input  csr_wr_data,
        input  trap_csr_wr_valid,
        input  trap_csr_wr_data
    );
    modport slave (
        input  cycles,
        input  instret,
        input  active_warps,
        input  thread_masks,
        input  mscratch,
        input  cta_csrs,
        input  cta_lane,
        input  csr_mstatus,
        input  csr_mtvec,
        input  csr_mepc,
        input  csr_mcause,
        input  csr_mtval,
        output csr_rd_wid,
        output csr_rd_cta_id,
        output csr_wr_valid,
        output csr_wr_wid,
        output csr_wr_data,
        output trap_csr_wr_valid,
        output trap_csr_wr_data
    );
endinterface
