module VX_cluster import VX_gpu_pkg::*, VX_tlb_pkg::*;
#(
    parameter CLUSTER_ID = 0,
    parameter string INSTANCE_ID = ""
) (
    input  wire                 clk,
    input  wire                 reset,
    VX_dcr_bus_if         dcr_bus_if,
    VX_mem_bus_if        mem_bus_if [L2_MEM_PORTS],
    VX_kmu_bus_if         kmu_bus_if[1],
    output wire                 busy
);
    VX_kmu_bus_if per_socket_kmu_bus_if[NUM_SOCKETS]();
    VX_kmu_bus_arb #(
        .NUM_INPUTS (1),
        .NUM_OUTPUTS (NUM_SOCKETS),
        .DEST_LSB   (KMU_DEST_LSB_CLUSTER),
        .OUT_BUF    ((NUM_SOCKETS > 1) ? 3 : 0)
    ) kmu_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (kmu_bus_if),
        .bus_out_if (per_socket_kmu_bus_if)
    );
    VX_gbar_bus_if per_socket_gbar_bus_if[NUM_SOCKETS]();
    VX_gbar_bus_if gbar_bus_if();
    VX_gbar_arb #(
        .NUM_REQS (NUM_SOCKETS),
        .REQ_OUT_BUF ((NUM_SOCKETS > 1) ? 3 : 0),
        .RSP_OUT_BUF ((NUM_SOCKETS > 1) ? 3 : 0)
    ) gbar_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (per_socket_gbar_bus_if),
        .bus_out_if (gbar_bus_if)
    );
    VX_gbar_unit #(
        .INSTANCE_ID ("")
    ) gbar_unit (
        .clk         (clk),
        .reset       (reset),
        .gbar_bus_if (gbar_bus_if)
    );
    VX_mem_bus_if #(
        .DATA_SIZE (64),
        .TAG_WIDTH (L2_TAG_WIDTH)
    ) per_socket_mem_bus_if[L2_NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (64),
        .TAG_WIDTH (L2_TAG_WIDTH)
    ) socket_mem_bus_if[L2_SOCKET_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (L2_SECTOR_SIZE),
        .TAG_WIDTH (L2_MEM_TAG_WIDTH)
    ) l2_mem_bus_if[L2_MEM_PORTS]();
    VX_cache_wrap #(
        .INSTANCE_ID    (""),
        .CACHE_SIZE     (1048576),
        .LINE_SIZE      (128),
        .SECTOR_SIZE    (L2_SECTOR_SIZE),
        .NUM_BANKS      (L2_NUM_BANKS),
        .NUM_WAYS       (8),
        .WORD_SIZE      (L2_WORD_SIZE),
        .NUM_REQS       (L2_NUM_REQS),
        .MEM_PORTS      (L2_MEM_PORTS),
        .CRSQ_SIZE      (0),
        .MSHR_SIZE      (16),
        .MRSQ_SIZE      (4),
        .MREQ_SIZE      (0),
        .LATENCY        (4),
        .TAG_WIDTH      (L2_TAG_WIDTH),
        .WRITE_ENABLE   (1),
        .WRITEBACK      (1),
        .DIRTY_BYTES    (0),
        .REPL_POLICY    (1),
        .CORE_OUT_BUF   (3),
        .MEM_OUT_BUF    (3),
        .NC_ENABLE      (1),
        .PASSTHRU       (!1),
        .IS_LLC         (L2_IS_LLC),
        .AMO_ENABLE     (0)
    ) l2cache (
        .clk            (clk),
        .reset          (reset),
        .core_bus_if    (per_socket_mem_bus_if),
        .mem_bus_if     (l2_mem_bus_if)
    );
    localparam NUM_DCR_GFX = 0;
    localparam NUM_DCR_REQS = NUM_SOCKETS + NUM_DCR_GFX;
    VX_dcr_bus_if per_socket_dcr_bus_if[NUM_DCR_REQS]();
    VX_dcr_arb #(
        .NUM_REQS    (NUM_DCR_REQS),
        .REQ_OUT_BUF ((NUM_DCR_REQS > 1) ? 1 : 0),
        .RSP_OUT_BUF ((NUM_DCR_REQS > 1) ? 1 : 0)
    ) dcr_socket_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (dcr_bus_if),
        .bus_out_if (per_socket_dcr_bus_if)
    );
    for (genvar i = 0; i < L2_SOCKET_REQS; ++i) begin : g_socket_l2
    assign per_socket_mem_bus_if[i].req_valid  = socket_mem_bus_if[i].req_valid; 
    assign per_socket_mem_bus_if[i].req_data   = socket_mem_bus_if[i].req_data; 
    assign socket_mem_bus_if[i].req_ready  = per_socket_mem_bus_if[i].req_ready; 
    assign socket_mem_bus_if[i].rsp_valid  = per_socket_mem_bus_if[i].rsp_valid; 
    assign socket_mem_bus_if[i].rsp_data   = per_socket_mem_bus_if[i].rsp_data; 
    assign per_socket_mem_bus_if[i].rsp_ready  = socket_mem_bus_if[i].rsp_ready;
    end
    for (genvar i = 0; i < L2_MEM_PORTS; ++i) begin : g_l2_mem_out
    assign mem_bus_if[i].req_valid  = l2_mem_bus_if[i].req_valid; 
    assign mem_bus_if[i].req_data   = l2_mem_bus_if[i].req_data; 
    assign l2_mem_bus_if[i].req_ready  = mem_bus_if[i].req_ready; 
    assign l2_mem_bus_if[i].rsp_valid  = mem_bus_if[i].rsp_valid; 
    assign l2_mem_bus_if[i].rsp_data   = mem_bus_if[i].rsp_data; 
    assign mem_bus_if[i].rsp_ready  = l2_mem_bus_if[i].rsp_ready;
    end
    wire [NUM_SOCKETS-1:0] per_socket_busy;
    wire mmu_busy = 1'b0;
    for (genvar socket_id = 0; socket_id < NUM_SOCKETS; ++socket_id) begin : g_sockets
        VX_socket #(
            .SOCKET_ID ((CLUSTER_ID * NUM_SOCKETS) + socket_id),
            .INSTANCE_ID ("")
        ) socket (
            .clk            (clk),
            .reset          (reset),
            .dcr_bus_if     (per_socket_dcr_bus_if[socket_id]),
            .mem_bus_if     (socket_mem_bus_if[socket_id * L1_MEM_PORTS +: L1_MEM_PORTS]),
            .kmu_bus_if     (per_socket_kmu_bus_if[socket_id +: 1]),
            .gbar_bus_if    (per_socket_gbar_bus_if[socket_id]),
            .busy           (per_socket_busy[socket_id])
        );
    end
    wire [NUM_SOCKETS-1:0] per_socket_kmu_valid;
    for (genvar i = 0; i < NUM_SOCKETS; ++i) begin : g_kmu_link_valid
        assign per_socket_kmu_valid[i] = per_socket_kmu_bus_if[i].valid;
    end
    wire launch_link_busy = kmu_bus_if[0].valid | (|per_socket_kmu_valid);
    wire busy_r;
    VX_pipe_register #( 
        .DATAW  ($bits(busy_r)), 
        .RESETW (1), 
        .DEPTH  ((NUM_SOCKETS > 1)) 
    ) __buffer_ex0 ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (dcr_bus_if.req_valid | (|per_socket_busy) | mmu_busy), 
        .data_out (busy_r) 
    );
    assign busy = busy_r | dcr_bus_if.req_valid | launch_link_busy;
endmodule
