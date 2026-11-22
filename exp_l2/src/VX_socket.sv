module VX_socket import VX_gpu_pkg::*, VX_tlb_pkg::*;
#(
    parameter SOCKET_ID = 0,
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_dcr_bus_if     dcr_bus_if,
    VX_mem_bus_if    mem_bus_if [L1_MEM_PORTS],
    VX_kmu_bus_if     kmu_bus_if[1],
    VX_gbar_bus_if   gbar_bus_if,
    output wire             busy
);
    VX_kmu_bus_if per_core_kmu_bus_if[1]();
    VX_kmu_bus_arb #(
        .NUM_INPUTS (1),
        .NUM_OUTPUTS (1),
        .DEST_LSB   (KMU_DEST_LSB_SOCKET),
        .OUT_BUF    ((1 > 1) ? 3 : 0)
    ) kmu_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (kmu_bus_if),
        .bus_out_if (per_core_kmu_bus_if)
    );
    VX_gbar_bus_if per_core_gbar_bus_if[1]();
    VX_gbar_arb #(
        .NUM_REQS (1),
        .REQ_OUT_BUF ((1 > 1) ? 3 : 0),
        .RSP_OUT_BUF ((1 > 1) ? 3 : 0)
    ) gbar_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (per_core_gbar_bus_if),
        .bus_out_if (gbar_bus_if)
    );
    VX_mem_bus_if #(
        .DATA_SIZE (ICACHE_WORD_SIZE),
        .TAG_WIDTH (ICACHE_TAG_WIDTH)
    ) per_core_icache_bus_if[1]();
    VX_mem_bus_if #(
        .DATA_SIZE (ICACHE_WORD_SIZE),
        .TAG_WIDTH (ICACHE_TAG_WIDTH)
    ) icache_phys_bus_if[1]();
    VX_mem_bus_if #(
        .DATA_SIZE (ICACHE_LINE_SIZE),
        .TAG_WIDTH (ICACHE_MEM_TAG_WIDTH)
    ) icache_mem_bus_if[1]();
    VX_cache_cluster #(
        .INSTANCE_ID    (""),
        .NUM_UNITS      (1),
        .NUM_INPUTS     (1),
        .TAG_SEL_IDX    (0),
        .CACHE_SIZE     (16384),
        .LINE_SIZE      (ICACHE_LINE_SIZE),
        .NUM_BANKS      (1),
        .NUM_WAYS       (4),
        .WORD_SIZE      (ICACHE_WORD_SIZE),
        .NUM_REQS       (1),
        .MEM_PORTS      (1),
        .CRSQ_SIZE      (0),
        .MSHR_SIZE      (16),
        .MRSQ_SIZE      (0),
        .MREQ_SIZE      (0),
        .LATENCY        (2),
        .TAG_WIDTH      (ICACHE_TAG_WIDTH),
        .WRITE_ENABLE   (0),
        .REPL_POLICY    (1),
        .NC_ENABLE      (0),
        .CORE_OUT_BUF   (3),
        .MEM_OUT_BUF    (3)
    ) icache (
        .clk            (clk),
        .reset          (reset),
        .core_bus_if    (icache_phys_bus_if),
        .mem_bus_if     (icache_mem_bus_if)
    );
    VX_mem_bus_if #(
        .DATA_SIZE (DCACHE_WORD_SIZE),
        .TAG_WIDTH (DCACHE_TAG_WIDTH)
    ) per_core_dcache_bus_if[1 * DCACHE_NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (DCACHE_WORD_SIZE),
        .TAG_WIDTH (DCACHE_TAG_WIDTH)
    ) dcache_phys_bus_if[1 * DCACHE_NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (DCACHE_SECTOR_SIZE),
        .TAG_WIDTH (DCACHE_MEM_TAG_WIDTH)
    ) dcache_mem_bus_if[L1_MEM_PORTS]();
    VX_cache_cluster #(
        .INSTANCE_ID    (""),
        .NUM_UNITS      (1),
        .NUM_INPUTS     (1),
        .TAG_SEL_IDX    (0),
        .CACHE_SIZE     (16384),
        .LINE_SIZE      (DCACHE_LINE_SIZE),
        .SECTOR_SIZE    (DCACHE_SECTOR_SIZE),
        .NUM_BANKS      (DCACHE_NUM_BANKS),
        .NUM_WAYS       (4),
        .WORD_SIZE      (DCACHE_WORD_SIZE),
        .NUM_REQS       (DCACHE_NUM_REQS),
        .MEM_PORTS      (L1_MEM_PORTS),
        .CRSQ_SIZE      (0),
        .MSHR_SIZE      (16),
        .MRSQ_SIZE      (4),
        .MREQ_SIZE      (0),
        .LATENCY        (2),
        .TAG_WIDTH      (DCACHE_TAG_WIDTH),
        .WRITE_ENABLE   (1),
        .WRITEBACK      (0),
        .DIRTY_BYTES    (0),
        .REPL_POLICY    (1),
        .NC_ENABLE      (1),
        .CORE_OUT_BUF   (3),
        .MEM_OUT_BUF    (3),
        .IS_LLC         (DCACHE_IS_LLC),
        .AMO_ENABLE     (0)
    ) dcache (
        .clk            (clk),
        .reset          (reset),
        .core_bus_if    (dcache_phys_bus_if),
        .mem_bus_if     (dcache_mem_bus_if)
    );
    for (genvar i = 0; i < 1 * DCACHE_NUM_REQS; ++i) begin : g_dcache_phys_passthru
    assign dcache_phys_bus_if[i].req_valid  = per_core_dcache_bus_if[i].req_valid; 
    assign dcache_phys_bus_if[i].req_data   = per_core_dcache_bus_if[i].req_data; 
    assign per_core_dcache_bus_if[i].req_ready  = dcache_phys_bus_if[i].req_ready; 
    assign per_core_dcache_bus_if[i].rsp_valid  = dcache_phys_bus_if[i].rsp_valid; 
    assign per_core_dcache_bus_if[i].rsp_data   = dcache_phys_bus_if[i].rsp_data; 
    assign dcache_phys_bus_if[i].rsp_ready  = per_core_dcache_bus_if[i].rsp_ready;
    end
    for (genvar i = 0; i < 1; ++i) begin : g_icache_phys_passthru
    assign icache_phys_bus_if[i].req_valid  = per_core_icache_bus_if[i].req_valid; 
    assign icache_phys_bus_if[i].req_data   = per_core_icache_bus_if[i].req_data; 
    assign per_core_icache_bus_if[i].req_ready  = icache_phys_bus_if[i].req_ready; 
    assign per_core_icache_bus_if[i].rsp_valid  = icache_phys_bus_if[i].rsp_valid; 
    assign per_core_icache_bus_if[i].rsp_data   = icache_phys_bus_if[i].rsp_data; 
    assign icache_phys_bus_if[i].rsp_ready  = per_core_icache_bus_if[i].rsp_ready;
    end
    localparam SOCKET_NUM_DCR_TEX  = 0 * 1;
    localparam SOCKET_NUM_DCR_REQS = 1 + SOCKET_NUM_DCR_TEX + 0;
    VX_dcr_bus_if per_core_dcr_bus_if[SOCKET_NUM_DCR_REQS]();
    VX_dcr_arb #(
        .NUM_REQS    (SOCKET_NUM_DCR_REQS),
        .REQ_OUT_BUF ((SOCKET_NUM_DCR_REQS > 1) ? 1 : 0),
        .RSP_OUT_BUF ((SOCKET_NUM_DCR_REQS > 1) ? 1 : 0)
    ) dcr_core_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (dcr_bus_if),
        .bus_out_if (per_core_dcr_bus_if)
    );
    for (genvar i = 0; i < L1_MEM_PORTS; ++i) begin : g_mem_bus_if
        if (i == 0) begin : g_i0
            VX_mem_bus_if #(
                .DATA_SIZE (64),
                .TAG_WIDTH (SOCKET_MEM_TAG_WIDTH)
            ) socket_arb_in_if[SOCKET_MEM_ARB_REQS]();
            VX_mem_bus_if #(
                .DATA_SIZE (64),
                .TAG_WIDTH (SOCKET_MEM_ARB_TAG_WIDTH)
            ) socket_arb_out_if[1]();
    /*verilator lint_off GENUNNAMED*/  
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_valid = icache_mem_bus_if[0].req_valid; 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.rw = icache_mem_bus_if[0].req_data.rw; 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.addr = icache_mem_bus_if[0].req_data.addr; 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.data = icache_mem_bus_if[0].req_data.data; 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.byteen = icache_mem_bus_if[0].req_data.byteen; 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.attr = icache_mem_bus_if[0].req_data.attr; 
    if (SOCKET_MEM_TAG_WIDTH != ICACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_TAG_WIDTH > ICACHE_MEM_TAG_WIDTH) begin 
                assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.tag = {icache_mem_bus_if[0].req_data.tag.uuid, {(SOCKET_MEM_TAG_WIDTH-ICACHE_MEM_TAG_WIDTH){1'b0}}, icache_mem_bus_if[0].req_data.tag.value}; 
            end else begin 
                assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.tag = {icache_mem_bus_if[0].req_data.tag.uuid, icache_mem_bus_if[0].req_data.tag.value[SOCKET_MEM_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end 
        end else begin 
            if (SOCKET_MEM_TAG_WIDTH > ICACHE_MEM_TAG_WIDTH) begin 
                assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.tag = {{(SOCKET_MEM_TAG_WIDTH-ICACHE_MEM_TAG_WIDTH){1'b0}}, icache_mem_bus_if[0].req_data.tag}; 
            end else begin 
                assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.tag = icache_mem_bus_if[0].req_data.tag[SOCKET_MEM_TAG_WIDTH-1:0]; 
            end 
        end 
    end else begin 
        assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_data.tag = icache_mem_bus_if[0].req_data.tag; 
    end 
    assign icache_mem_bus_if[0].req_ready = socket_arb_in_if[ICACHE_MEM_ARB_IDX].req_ready; 
    assign icache_mem_bus_if[0].rsp_valid = socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_valid; 
    assign icache_mem_bus_if[0].rsp_data.data = socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.data; 
    if (SOCKET_MEM_TAG_WIDTH != ICACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_TAG_WIDTH > ICACHE_MEM_TAG_WIDTH) begin 
                assign icache_mem_bus_if[0].rsp_data.tag = {socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag.uuid, socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag.value[ICACHE_MEM_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end else begin 
                assign icache_mem_bus_if[0].rsp_data.tag = {socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag.uuid, {(ICACHE_MEM_TAG_WIDTH-SOCKET_MEM_TAG_WIDTH){1'b0}}, socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag.value}; 
            end 
        end else begin 
            if (SOCKET_MEM_TAG_WIDTH > ICACHE_MEM_TAG_WIDTH) begin 
                assign icache_mem_bus_if[0].rsp_data.tag = socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag[ICACHE_MEM_TAG_WIDTH-1:0]; 
            end else begin 
                assign icache_mem_bus_if[0].rsp_data.tag = {{(ICACHE_MEM_TAG_WIDTH-SOCKET_MEM_TAG_WIDTH){1'b0}}, socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag}; 
            end 
        end 
    end else begin 
        assign icache_mem_bus_if[0].rsp_data.tag = socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_data.tag; 
    end 
    assign socket_arb_in_if[ICACHE_MEM_ARB_IDX].rsp_ready = icache_mem_bus_if[0].rsp_ready 
    /*verilator lint_on GENUNNAMED*/ ;
    /*verilator lint_off GENUNNAMED*/  
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_valid = dcache_mem_bus_if[0].req_valid; 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.rw = dcache_mem_bus_if[0].req_data.rw; 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.addr = dcache_mem_bus_if[0].req_data.addr; 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.data = dcache_mem_bus_if[0].req_data.data; 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.byteen = dcache_mem_bus_if[0].req_data.byteen; 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.attr = dcache_mem_bus_if[0].req_data.attr; 
    if (SOCKET_MEM_TAG_WIDTH != DCACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.tag = {dcache_mem_bus_if[0].req_data.tag.uuid, {(SOCKET_MEM_TAG_WIDTH-DCACHE_MEM_TAG_WIDTH){1'b0}}, dcache_mem_bus_if[0].req_data.tag.value}; 
            end else begin 
                assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.tag = {dcache_mem_bus_if[0].req_data.tag.uuid, dcache_mem_bus_if[0].req_data.tag.value[SOCKET_MEM_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end 
        end else begin 
            if (SOCKET_MEM_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.tag = {{(SOCKET_MEM_TAG_WIDTH-DCACHE_MEM_TAG_WIDTH){1'b0}}, dcache_mem_bus_if[0].req_data.tag}; 
            end else begin 
                assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.tag = dcache_mem_bus_if[0].req_data.tag[SOCKET_MEM_TAG_WIDTH-1:0]; 
            end 
        end 
    end else begin 
        assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_data.tag = dcache_mem_bus_if[0].req_data.tag; 
    end 
    assign dcache_mem_bus_if[0].req_ready = socket_arb_in_if[DCACHE_MEM_ARB_IDX].req_ready; 
    assign dcache_mem_bus_if[0].rsp_valid = socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_valid; 
    assign dcache_mem_bus_if[0].rsp_data.data = socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.data; 
    if (SOCKET_MEM_TAG_WIDTH != DCACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign dcache_mem_bus_if[0].rsp_data.tag = {socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag.uuid, socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag.value[DCACHE_MEM_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end else begin 
                assign dcache_mem_bus_if[0].rsp_data.tag = {socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag.uuid, {(DCACHE_MEM_TAG_WIDTH-SOCKET_MEM_TAG_WIDTH){1'b0}}, socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag.value}; 
            end 
        end else begin 
            if (SOCKET_MEM_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign dcache_mem_bus_if[0].rsp_data.tag = socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag[DCACHE_MEM_TAG_WIDTH-1:0]; 
            end else begin 
                assign dcache_mem_bus_if[0].rsp_data.tag = {{(DCACHE_MEM_TAG_WIDTH-SOCKET_MEM_TAG_WIDTH){1'b0}}, socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag}; 
            end 
        end 
    end else begin 
        assign dcache_mem_bus_if[0].rsp_data.tag = socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_data.tag; 
    end 
    assign socket_arb_in_if[DCACHE_MEM_ARB_IDX].rsp_ready = dcache_mem_bus_if[0].rsp_ready 
    /*verilator lint_on GENUNNAMED*/ ;
            VX_mem_bus_arb #(
                .NUM_INPUTS (SOCKET_MEM_ARB_REQS),
                .NUM_OUTPUTS(1),
                .DATA_SIZE  (64),
                .TAG_WIDTH  (SOCKET_MEM_TAG_WIDTH),
                .TAG_SEL_IDX(0),
                .ARBITER    ("P"),  
                .REQ_OUT_BUF(3),
                .RSP_OUT_BUF(3)
            ) mem_arb (
                .clk        (clk),
                .reset      (reset),
                .bus_in_if  (socket_arb_in_if),
                .bus_out_if (socket_arb_out_if)
            );
    assign mem_bus_if[0].req_valid  = socket_arb_out_if[0].req_valid; 
    assign mem_bus_if[0].req_data   = socket_arb_out_if[0].req_data; 
    assign socket_arb_out_if[0].req_ready  = mem_bus_if[0].req_ready; 
    assign socket_arb_out_if[0].rsp_valid  = mem_bus_if[0].rsp_valid; 
    assign socket_arb_out_if[0].rsp_data   = mem_bus_if[0].rsp_data; 
    assign mem_bus_if[0].rsp_ready  = socket_arb_out_if[0].rsp_ready;
        end else begin : g_i
            VX_mem_bus_if #(
                .DATA_SIZE (64),
                .TAG_WIDTH (SOCKET_MEM_ARB_TAG_WIDTH)
            ) l1_mem_arb_bus_if();
    /*verilator lint_off GENUNNAMED*/  
    assign l1_mem_arb_bus_if.req_valid = dcache_mem_bus_if[i].req_valid; 
    assign l1_mem_arb_bus_if.req_data.rw = dcache_mem_bus_if[i].req_data.rw; 
    assign l1_mem_arb_bus_if.req_data.addr = dcache_mem_bus_if[i].req_data.addr; 
    assign l1_mem_arb_bus_if.req_data.data = dcache_mem_bus_if[i].req_data.data; 
    assign l1_mem_arb_bus_if.req_data.byteen = dcache_mem_bus_if[i].req_data.byteen; 
    assign l1_mem_arb_bus_if.req_data.attr = dcache_mem_bus_if[i].req_data.attr; 
    if (SOCKET_MEM_ARB_TAG_WIDTH != DCACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_ARB_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign l1_mem_arb_bus_if.req_data.tag = {dcache_mem_bus_if[i].req_data.tag.uuid, {(SOCKET_MEM_ARB_TAG_WIDTH-DCACHE_MEM_TAG_WIDTH){1'b0}}, dcache_mem_bus_if[i].req_data.tag.value}; 
            end else begin 
                assign l1_mem_arb_bus_if.req_data.tag = {dcache_mem_bus_if[i].req_data.tag.uuid, dcache_mem_bus_if[i].req_data.tag.value[SOCKET_MEM_ARB_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end 
        end else begin 
            if (SOCKET_MEM_ARB_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign l1_mem_arb_bus_if.req_data.tag = {{(SOCKET_MEM_ARB_TAG_WIDTH-DCACHE_MEM_TAG_WIDTH){1'b0}}, dcache_mem_bus_if[i].req_data.tag}; 
            end else begin 
                assign l1_mem_arb_bus_if.req_data.tag = dcache_mem_bus_if[i].req_data.tag[SOCKET_MEM_ARB_TAG_WIDTH-1:0]; 
            end 
        end 
    end else begin 
        assign l1_mem_arb_bus_if.req_data.tag = dcache_mem_bus_if[i].req_data.tag; 
    end 
    assign dcache_mem_bus_if[i].req_ready = l1_mem_arb_bus_if.req_ready; 
    assign dcache_mem_bus_if[i].rsp_valid = l1_mem_arb_bus_if.rsp_valid; 
    assign dcache_mem_bus_if[i].rsp_data.data = l1_mem_arb_bus_if.rsp_data.data; 
    if (SOCKET_MEM_ARB_TAG_WIDTH != DCACHE_MEM_TAG_WIDTH) begin 
        if (UUID_WIDTH != 0) begin 
            if (SOCKET_MEM_ARB_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign dcache_mem_bus_if[i].rsp_data.tag = {l1_mem_arb_bus_if.rsp_data.tag.uuid, l1_mem_arb_bus_if.rsp_data.tag.value[DCACHE_MEM_TAG_WIDTH-UUID_WIDTH-1:0]}; 
            end else begin 
                assign dcache_mem_bus_if[i].rsp_data.tag = {l1_mem_arb_bus_if.rsp_data.tag.uuid, {(DCACHE_MEM_TAG_WIDTH-SOCKET_MEM_ARB_TAG_WIDTH){1'b0}}, l1_mem_arb_bus_if.rsp_data.tag.value}; 
            end 
        end else begin 
            if (SOCKET_MEM_ARB_TAG_WIDTH > DCACHE_MEM_TAG_WIDTH) begin 
                assign dcache_mem_bus_if[i].rsp_data.tag = l1_mem_arb_bus_if.rsp_data.tag[DCACHE_MEM_TAG_WIDTH-1:0]; 
            end else begin 
                assign dcache_mem_bus_if[i].rsp_data.tag = {{(DCACHE_MEM_TAG_WIDTH-SOCKET_MEM_ARB_TAG_WIDTH){1'b0}}, l1_mem_arb_bus_if.rsp_data.tag}; 
            end 
        end 
    end else begin 
        assign dcache_mem_bus_if[i].rsp_data.tag = l1_mem_arb_bus_if.rsp_data.tag; 
    end 
    assign l1_mem_arb_bus_if.rsp_ready = dcache_mem_bus_if[i].rsp_ready 
    /*verilator lint_on GENUNNAMED*/ ;
    assign mem_bus_if[i].req_valid  = l1_mem_arb_bus_if.req_valid; 
    assign mem_bus_if[i].req_data   = l1_mem_arb_bus_if.req_data; 
    assign l1_mem_arb_bus_if.req_ready  = mem_bus_if[i].req_ready; 
    assign l1_mem_arb_bus_if.rsp_valid  = mem_bus_if[i].rsp_valid; 
    assign l1_mem_arb_bus_if.rsp_data   = mem_bus_if[i].rsp_data; 
    assign mem_bus_if[i].rsp_ready  = l1_mem_arb_bus_if.rsp_ready;
        end
    end
    wire [1-1:0] per_core_busy;
    for (genvar core_id = 0; core_id < 1; ++core_id) begin : g_cores
        VX_core #(
            .CORE_ID  ((SOCKET_ID * 1) + core_id),
            .INSTANCE_ID ("")
        ) core (
            .clk            (clk),
            .reset          (reset),
            .dcr_bus_if     (per_core_dcr_bus_if[core_id]),
            .dcache_bus_if  (per_core_dcache_bus_if[core_id * DCACHE_NUM_REQS +: DCACHE_NUM_REQS]),
            .icache_bus_if  (per_core_icache_bus_if[core_id]),
            .kmu_bus_if     (per_core_kmu_bus_if[core_id]),
            .gbar_bus_if    (per_core_gbar_bus_if[core_id]),
            .busy           (per_core_busy[core_id])
        );
    end
    wire [1-1:0] per_core_kmu_valid;
    for (genvar i = 0; i < 1; ++i) begin : g_kmu_link_valid
        assign per_core_kmu_valid[i] = per_core_kmu_bus_if[i].valid;
    end
    wire busy_r;
    VX_pipe_register #( 
        .DATAW  ($bits(busy_r)), 
        .RESETW (1), 
        .DEPTH  ((1 > 1)) 
    ) __buffer_ex0 ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (dcr_bus_if.req_valid | (|per_core_busy)), 
        .data_out (busy_r) 
    );
    assign busy = busy_r | dcr_bus_if.req_valid | kmu_bus_if[0].valid | (|per_core_kmu_valid);
endmodule
