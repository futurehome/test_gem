module VX_tlb_l1 import VX_gpu_pkg::*, VX_tlb_pkg::*; #(
    parameter NUM_REQS    = DCACHE_NUM_REQS,
    parameter TLB_SIZE     = 16,
    parameter MSHR_SIZE    = 4,
    parameter REPLAY_DEPTH = 2,
    parameter PAYLOAD_W    = 1,
    parameter ID_WIDTH     = $clog2(MSHR_SIZE)
) (
    input wire clk,
    input wire reset,
    input  wire [NUM_REQS-1:0][TLB_VPN_WIDTH-1:0]   lookup_vpn,
    output wire [NUM_REQS-1:0]                       lookup_hit,
    output wire [NUM_REQS-1:0][TLB_PPN_WIDTH-1:0]    lookup_ppn,
    input  wire [NUM_REQS-1:0][$bits(tlb_access_e)-1:0] lookup_acc,
    input  wire [NUM_REQS-1:0]                       lookup_amo,
    output wire [NUM_REQS-1:0]                       lookup_perm,
    input  wire [NUM_REQS-1:0]                       access_hit,
    output wire [NUM_REQS-1:0]                       mshr_match,
    input  wire                      park_valid,
    input  wire [TLB_VPN_WIDTH-1:0]  park_vpn,
    input  tlb_access_e              park_access,
    input  wire                      park_amo,
    input  wire [((($clog2(NUM_REQS)) > 0) ? ($clog2(NUM_REQS)) : 1)-1:0] park_lane,
    input  wire [PAYLOAD_W-1:0]      park_payload,
    output wire                      park_ready,
    output wire                       replay_valid,
    output wire [PAYLOAD_W-1:0]       replay_payload,
    output wire [TLB_PPN_WIDTH-1:0]   replay_ppn,
    output wire [TLB_LEVEL_WIDTH-1:0] replay_level,
    output wire [TLB_FLAGS_WIDTH-1:0] replay_flags,
    input  wire                       replay_ready,
    output wire                       kill_valid,
    input  wire                       kill_ready,
    output wire                       mshr_fault_valid,
    output wire [TLB_VPN_WIDTH-1:0]   mshr_fault_vpn,
    output tlb_access_e               mshr_fault_access,
    VX_tlb_bus_if  tlb_bus_if,
    input  wire                       flush,
    output wire                       empty
);
    wire               install_valid;
    tlb_entry_t        install_entry;
    wire               install_evict;
    VX_tlb_cam #(
        .NUM_REQS (NUM_REQS),
        .TLB_SIZE  (TLB_SIZE)
    ) cam (
        .clk           (clk),
        .reset         (reset),
        .lookup_vpn    (lookup_vpn),
        .lookup_hit    (lookup_hit),
        .lookup_ppn    (lookup_ppn),
        . lookup_flags (),
        .lookup_acc    (lookup_acc),
        .lookup_amo    (lookup_amo),
        .lookup_perm   (lookup_perm),
        . lookup_ppn_raw (),
        . lookup_level (),
        .access_hit    (access_hit),
        .install_valid (install_valid),
        .install_entry (install_entry),
        .install_evict (install_evict),
        .flush         (flush)
    );
    wire [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   tlb_req_id;
    tlb_access_e               tlb_req_access;
    wire                       tlb_req_amo;
    wire [TLB_VPN_WIDTH-1:0]   tlb_req_vpn;
    wire                       drain_valid;
    wire [PAYLOAD_W-1:0]       drain_qdata;
    wire                       drain_fault;
    wire [TLB_PPN_WIDTH-1:0]   drain_ppn;
    wire [TLB_LEVEL_WIDTH-1:0] drain_level;
    wire [TLB_FLAGS_WIDTH-1:0] drain_flags;
    assign replay_valid   = drain_valid && !drain_fault;
    assign replay_payload = drain_qdata;
    assign replay_ppn     = drain_ppn;
    assign replay_level   = drain_level;
    assign replay_flags   = drain_flags;
    assign kill_valid     = drain_valid && drain_fault;
    wire drain_ready = drain_fault ? kill_ready : replay_ready;
    VX_tlb_mshr #(
        .NUM_REQS  (NUM_REQS),
        .MSHR_SIZE (MSHR_SIZE),
        .QDATA_W   (PAYLOAD_W),
        .QDEPTH    (REPLAY_DEPTH),
        .DEDUP_LIVE_EXCLUDES_FAULT (1),
        .ID_WIDTH  (ID_WIDTH)
    ) mshr (
        .clk           (clk),
        .reset         (reset),
        .probe_vpn     (lookup_vpn),
        .probe_match   (mshr_match),
        .alloc_valid   (park_valid),
        .alloc_vpn     (park_vpn),
        .alloc_access  (park_access),
        .alloc_amo     (park_amo),
        .alloc_lane    (park_lane),
        .alloc_qdata   (park_payload),
        .alloc_ready   (park_ready),
        .issue_valid   (tlb_bus_if.req_valid),
        .issue_slot    (tlb_req_id),
        .issue_access  (tlb_req_access),
        .issue_amo     (tlb_req_amo),
        .issue_vpn     (tlb_req_vpn),
        .issue_ready   (tlb_bus_if.req_ready),
        .fill_valid    (tlb_bus_if.rsp_valid),
        .fill_slot     (tlb_bus_if.rsp_data.id),
        .fill_fault    (tlb_bus_if.rsp_data.fault),
        .fill_level    (tlb_bus_if.rsp_data.level),
        .fill_ppn      (tlb_bus_if.rsp_data.ppn),
        .fill_flags    (tlb_bus_if.rsp_data.flags),
        .fill_ready    (tlb_bus_if.rsp_ready),
        .install_valid (install_valid),
        .install_entry (install_entry),
        .fault_valid   (mshr_fault_valid),
        .fault_vpn     (mshr_fault_vpn),
        .fault_access  (mshr_fault_access),
        .drain_valid   (drain_valid),
        .drain_qdata   (drain_qdata),
        .drain_fault   (drain_fault),
        .drain_ppn     (drain_ppn),
        .drain_level   (drain_level),
        .drain_flags   (drain_flags),
        .drain_ready   (drain_ready),
        .flush         (flush),
        .empty         (empty)
    );
    assign tlb_bus_if.req_data = '{
        id:     tlb_req_id,
        access: tlb_req_access,
        amo:    tlb_req_amo,
        vpn:    tlb_req_vpn
    };
endmodule
