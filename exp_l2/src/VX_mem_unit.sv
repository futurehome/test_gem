module VX_mem_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    output wire             empty,
    VX_lsu_mem_if     lsu_mem_if [1],
    VX_dcr_flush_if   dcr_flush_if,
    VX_mem_bus_if    dcache_bus_if [DCACHE_NUM_REQS]
);
    wire [1-1:0] per_block_path_empty;
    wire [1-1:0] per_block_adapter_empty;
    wire [1-1:0] per_block_empty;
    assign per_block_empty = per_block_path_empty & per_block_adapter_empty;
    VX_lsu_mem_if #(
        .NUM_LANES (4),
        .DATA_SIZE (LSU_WORD_SIZE),
        .TAG_WIDTH (LSU_TAG_WIDTH)
    ) lsu_dcache_if[1]();
    localparam LMEM_ADDR_WIDTH = 14 - $clog2(LSU_WORD_SIZE);
    VX_lsu_mem_if #(
        .NUM_LANES (4),
        .DATA_SIZE (LSU_WORD_SIZE),
        .TAG_WIDTH (LSU_TAG_WIDTH)
    ) lsu_lmem_if[1]();
    for (genvar i = 0; i < 1; ++i) begin : g_lmem_switches
        VX_lmem_switch #(
            .GLOBAL_OUT_BUF(1),
            .LOCAL_OUT_BUF(1),
            .RSP_OUT_BUF  (1),
            .ARBITER      ("P")
        ) lmem_switch (
            .clk          (clk),
            .reset        (reset),
            .lsu_in_if    (lsu_mem_if[i]),
            .global_out_if(lsu_dcache_if[i]),
            .local_out_if (lsu_lmem_if[i])
        );
    end
    VX_mem_bus_if #(
        .DATA_SIZE (LSU_WORD_SIZE),
        .TAG_WIDTH (LSU_TAG_WIDTH)
    ) lmem_adapt_if[LSU_NUM_REQS]();
    for (genvar i = 0; i < 1; ++i) begin : g_lmem_adapters
        VX_mem_bus_if #(
            .DATA_SIZE (LSU_WORD_SIZE),
            .TAG_WIDTH (LSU_TAG_WIDTH)
        ) lmem_block_if[4]();
        VX_lsu_adapter #(
            .NUM_LANES    (4),
            .DATA_SIZE    (LSU_WORD_SIZE),
            .TAG_WIDTH    (LSU_TAG_WIDTH),
            .TAG_SEL_BITS (LSU_TAG_WIDTH - UUID_WIDTH),
            .ARBITER      ("P"),
            .REQ_OUT_BUF  (3),
            .RSP_OUT_BUF  (0)
        ) lmem_adapter (
            .clk        (clk),
            .reset      (reset),
            .lsu_mem_if (lsu_lmem_if[i]),
            .mem_bus_if (lmem_block_if)
        );
        for (genvar j = 0; j < 4; ++j) begin : g_lmem_adapt_if
    assign lmem_adapt_if[i * 4 + j].req_valid  = lmem_block_if[j].req_valid; 
    assign lmem_adapt_if[i * 4 + j].req_data   = lmem_block_if[j].req_data; 
    assign lmem_block_if[j].req_ready  = lmem_adapt_if[i * 4 + j].req_ready; 
    assign lmem_block_if[j].rsp_valid  = lmem_adapt_if[i * 4 + j].rsp_valid; 
    assign lmem_block_if[j].rsp_data   = lmem_adapt_if[i * 4 + j].rsp_data; 
    assign lmem_adapt_if[i * 4 + j].rsp_ready  = lmem_block_if[j].rsp_ready;
        end
    end
    VX_mem_bus_if #(
        .DATA_SIZE   (LMEM_DMA_DATA_SIZE),
        .TAG_WIDTH   (LMEM_DMA_TAG_WIDTH),
        .ATTR_WIDTH  (LMEM_DMA_ATTR_W),
        .ADDR_WIDTH  (LMEM_DMA_ADDR_WIDTH)
    ) lmem_dma_if();
    localparam LMEM_DMA_IN_TAG_W = LMEM_DMA_IN_TAG_MAX;
    if (LMEM_DMA_INPUTS > 0) begin : g_lmem_dma
        VX_mem_bus_if #(
            .DATA_SIZE   (LMEM_DMA_DATA_SIZE),
            .TAG_WIDTH   (LMEM_DMA_IN_TAG_W),
            .ATTR_WIDTH  (LMEM_DMA_ATTR_W),
            .ADDR_WIDTH  (LMEM_DMA_ADDR_WIDTH)
        ) dma_arb_in_if[LMEM_DMA_INPUTS]();
        VX_mem_bus_if #(
            .DATA_SIZE   (LMEM_DMA_DATA_SIZE),
            .TAG_WIDTH   (LMEM_DMA_TAG_WIDTH),
            .ATTR_WIDTH  (LMEM_DMA_ATTR_W),
            .ADDR_WIDTH  (LMEM_DMA_ADDR_WIDTH)
        ) dma_arb_out_if[1]();
        VX_mem_bus_arb #(
            .NUM_INPUTS  (LMEM_DMA_INPUTS),
            .NUM_OUTPUTS (1),
            .DATA_SIZE   (LMEM_DMA_DATA_SIZE),
            .TAG_WIDTH   (LMEM_DMA_IN_TAG_W),
            .ATTR_WIDTH  (LMEM_DMA_ATTR_W),
            .ADDR_WIDTH  (LMEM_DMA_ADDR_WIDTH),
            .ARBITER     ("P")
        ) lmem_dma_arb (
            .clk         (clk),
            .reset       (reset),
            .bus_in_if   (dma_arb_in_if),
            .bus_out_if  (dma_arb_out_if)
        );
    assign lmem_dma_if.req_valid  = dma_arb_out_if[0].req_valid; 
    assign lmem_dma_if.req_data   = dma_arb_out_if[0].req_data; 
    assign dma_arb_out_if[0].req_ready  = lmem_dma_if.req_ready; 
    assign dma_arb_out_if[0].rsp_valid  = lmem_dma_if.rsp_valid; 
    assign dma_arb_out_if[0].rsp_data   = lmem_dma_if.rsp_data; 
    assign lmem_dma_if.rsp_ready  = dma_arb_out_if[0].rsp_ready;
    end else begin : g_no_lmem_dma
        assign lmem_dma_if.req_valid = 1'b0;
        assign lmem_dma_if.req_data  = '0;
        assign lmem_dma_if.rsp_ready = 1'b0;
    end
    VX_local_mem #(
        .INSTANCE_ID (""),
        .SIZE        (1 << 14),
        .NUM_REQS    (LSU_NUM_REQS),
        .NUM_BANKS   (4),
        .WORD_SIZE   (LSU_WORD_SIZE),
        .ADDR_WIDTH  (LMEM_ADDR_WIDTH),
        .TAG_WIDTH   (LSU_TAG_WIDTH),
        .DMA_ENABLE  (LMEM_DMA_EN),
        .DMA_TAG_WIDTH (LMEM_DMA_TAG_WIDTH),
        .AMO_ENABLE  (0),
        .OUT_BUF     (3)
    ) local_mem (
        .clk         (clk),
        .reset       (reset),
        .dma_bus_if  (lmem_dma_if),
        .lsu_bus_if  (lmem_adapt_if)
    );
    VX_lsu_mem_if #(
        .NUM_LANES (DCACHE_CHANNELS),
        .DATA_SIZE (DCACHE_WORD_SIZE),
        .TAG_WIDTH (DCACHE_CORE_TAG_WIDTH)
    ) dcache_coalesced_if[1]();
    if ((4 > 1) && (DCACHE_WORD_SIZE > LSU_WORD_SIZE)) begin : g_coalescing
        for (genvar i = 0; i < 1; ++i) begin : g_coalescers
            VX_mem_coalescer #(
                .INSTANCE_ID    (""),
                .NUM_REQS       (4),
                .DATA_IN_SIZE   (LSU_WORD_SIZE),
                .DATA_OUT_SIZE  (DCACHE_WORD_SIZE),
                .ADDR_WIDTH     (LSU_ADDR_WIDTH),
                .USER_WIDTH     (MEM_ATTR_WIDTH),
                .TAG_WIDTH      (LSU_TAG_WIDTH),
                .UUID_WIDTH     (UUID_WIDTH),
                .QUEUE_SIZE     (LSU_QUEUE_OUT_SIZE),
                .PERF_CTR_BITS  (PERF_CTR_BITS)
            ) mem_coalescer (
                .clk            (clk),
                .reset          (reset),
                . misses (),
                .empty          (per_block_path_empty[i]),
                .in_req_valid   (lsu_dcache_if[i].req_valid),
                .in_req_mask    (lsu_dcache_if[i].req_data.mask),
                .in_req_rw      (lsu_dcache_if[i].req_data.rw),
                .in_req_byteen  (lsu_dcache_if[i].req_data.byteen),
                .in_req_addr    (lsu_dcache_if[i].req_data.addr),
                .in_req_user    (lsu_dcache_if[i].req_data.user),
                .in_req_no_merge(lsu_dcache_if[i].req_data.user[0][MEM_ATTR_AMO_OFFS]),
                .in_req_data    (lsu_dcache_if[i].req_data.data),
                .in_req_tag     (lsu_dcache_if[i].req_data.tag),
                .in_req_ready   (lsu_dcache_if[i].req_ready),
                .in_rsp_valid   (lsu_dcache_if[i].rsp_valid),
                .in_rsp_mask    (lsu_dcache_if[i].rsp_data.mask),
                .in_rsp_data    (lsu_dcache_if[i].rsp_data.data),
                .in_rsp_tag     (lsu_dcache_if[i].rsp_data.tag),
                .in_rsp_ready   (lsu_dcache_if[i].rsp_ready),
                .out_req_valid  (dcache_coalesced_if[i].req_valid),
                .out_req_mask   (dcache_coalesced_if[i].req_data.mask),
                .out_req_rw     (dcache_coalesced_if[i].req_data.rw),
                .out_req_byteen (dcache_coalesced_if[i].req_data.byteen),
                .out_req_addr   (dcache_coalesced_if[i].req_data.addr),
                .out_req_user   (dcache_coalesced_if[i].req_data.user),
                .out_req_data   (dcache_coalesced_if[i].req_data.data),
                .out_req_tag    (dcache_coalesced_if[i].req_data.tag),
                .out_req_ready  (dcache_coalesced_if[i].req_ready),
                .out_rsp_valid  (dcache_coalesced_if[i].rsp_valid),
                .out_rsp_mask   (dcache_coalesced_if[i].rsp_data.mask),
                .out_rsp_data   (dcache_coalesced_if[i].rsp_data.data),
                .out_rsp_tag    (dcache_coalesced_if[i].rsp_data.tag),
                .out_rsp_ready  (dcache_coalesced_if[i].rsp_ready)
            );
        end
    end else begin : g_no_coalescing
        for (genvar i = 0; i < 1; ++i) begin : g_dcache_coalesced_if
    assign dcache_coalesced_if[i].req_valid  = lsu_dcache_if[i].req_valid; 
    assign dcache_coalesced_if[i].req_data   = lsu_dcache_if[i].req_data; 
    assign lsu_dcache_if[i].req_ready  = dcache_coalesced_if[i].req_ready; 
    assign lsu_dcache_if[i].rsp_valid  = dcache_coalesced_if[i].rsp_valid; 
    assign lsu_dcache_if[i].rsp_data   = dcache_coalesced_if[i].rsp_data; 
    assign dcache_coalesced_if[i].rsp_ready  = lsu_dcache_if[i].rsp_ready;
            assign per_block_path_empty[i] = ~dcache_coalesced_if[i].req_valid;
        end
    end
    for (genvar i = 0; i < 1; ++i) begin : g_dcache_adapters
        VX_mem_bus_if #(
            .DATA_SIZE (DCACHE_WORD_SIZE),
            .TAG_WIDTH (DCACHE_CORE_TAG_WIDTH)
        ) dcache_bus_tmp_if[DCACHE_CHANNELS]();
        VX_lsu_adapter #(
            .NUM_LANES    (DCACHE_CHANNELS),
            .DATA_SIZE    (DCACHE_WORD_SIZE),
            .TAG_WIDTH    (DCACHE_CORE_TAG_WIDTH),
            .TAG_SEL_BITS (DCACHE_CORE_TAG_WIDTH - UUID_WIDTH),
            .ARBITER      ("P"),
            .REQ_OUT_BUF  (3),  
            .RSP_OUT_BUF  (0)
        ) dcache_adapter (
            .clk        (clk),
            .reset      (reset),
            .lsu_mem_if (dcache_coalesced_if[i]),
            .mem_bus_if (dcache_bus_tmp_if)
        );
        wire [DCACHE_CHANNELS-1:0] adapter_req_valid;
        for (genvar j = 0; j < DCACHE_CHANNELS; ++j) begin : g_adapter_req_valid
            assign adapter_req_valid[j] = dcache_bus_tmp_if[j].req_valid;
        end
        assign per_block_adapter_empty[i] = ~(| adapter_req_valid);
        for (genvar j = 0; j < DCACHE_CHANNELS; ++j) begin : g_dcache_bus_if
            if (i == 0 && j == 0) begin : g_flush_port
                VX_dcr_flush #(
                    .WORD_SIZE (DCACHE_WORD_SIZE),
                    .TAG_WIDTH (DCACHE_CORE_TAG_WIDTH),
                    .REQ_OUT_BUF (3)  
                ) dcr_flush (
                    .clk          (clk),
                    .reset        (reset),
                    .dcr_flush_if (dcr_flush_if),
                    .core_bus_if  (dcache_bus_tmp_if[0]),
                    .cache_bus_if (dcache_bus_if[0])
                );
            end else begin : g_passthru_port
    /*verilator lint_off GENUNNAMED*/  
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_valid = dcache_bus_tmp_if[j].req_valid; 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.rw = dcache_bus_tmp_if[j].req_data.rw; 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.addr = dcache_bus_tmp_if[j].req_data.addr; 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.data = dcache_bus_tmp_if[j].req_data.data; 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.byteen = dcache_bus_tmp_if[j].req_data.byteen; 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.attr = dcache_bus_tmp_if[j].req_data.attr; 
    if (DCACHE_TAG_WIDTH_BASE != DCACHE_CORE_TAG_WIDTH) begin 
        if (0 != 0) begin 
            if (DCACHE_TAG_WIDTH_BASE > DCACHE_CORE_TAG_WIDTH) begin 
                assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.tag = {dcache_bus_tmp_if[j].req_data.tag.uuid, {(DCACHE_TAG_WIDTH_BASE-DCACHE_CORE_TAG_WIDTH){1'b0}}, dcache_bus_tmp_if[j].req_data.tag.value}; 
            end else begin 
                assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.tag = {dcache_bus_tmp_if[j].req_data.tag.uuid, dcache_bus_tmp_if[j].req_data.tag.value[DCACHE_TAG_WIDTH_BASE-0-1:0]}; 
            end 
        end else begin 
            if (DCACHE_TAG_WIDTH_BASE > DCACHE_CORE_TAG_WIDTH) begin 
                assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.tag = {{(DCACHE_TAG_WIDTH_BASE-DCACHE_CORE_TAG_WIDTH){1'b0}}, dcache_bus_tmp_if[j].req_data.tag}; 
            end else begin 
                assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.tag = dcache_bus_tmp_if[j].req_data.tag[DCACHE_TAG_WIDTH_BASE-1:0]; 
            end 
        end 
    end else begin 
        assign dcache_bus_if[i * DCACHE_CHANNELS + j].req_data.tag = dcache_bus_tmp_if[j].req_data.tag; 
    end 
    assign dcache_bus_tmp_if[j].req_ready = dcache_bus_if[i * DCACHE_CHANNELS + j].req_ready; 
    assign dcache_bus_tmp_if[j].rsp_valid = dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_valid; 
    assign dcache_bus_tmp_if[j].rsp_data.data = dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.data; 
    if (DCACHE_TAG_WIDTH_BASE != DCACHE_CORE_TAG_WIDTH) begin 
        if (0 != 0) begin 
            if (DCACHE_TAG_WIDTH_BASE > DCACHE_CORE_TAG_WIDTH) begin 
                assign dcache_bus_tmp_if[j].rsp_data.tag = {dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag.uuid, dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag.value[DCACHE_CORE_TAG_WIDTH-0-1:0]}; 
            end else begin 
                assign dcache_bus_tmp_if[j].rsp_data.tag = {dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag.uuid, {(DCACHE_CORE_TAG_WIDTH-DCACHE_TAG_WIDTH_BASE){1'b0}}, dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag.value}; 
            end 
        end else begin 
            if (DCACHE_TAG_WIDTH_BASE > DCACHE_CORE_TAG_WIDTH) begin 
                assign dcache_bus_tmp_if[j].rsp_data.tag = dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag[DCACHE_CORE_TAG_WIDTH-1:0]; 
            end else begin 
                assign dcache_bus_tmp_if[j].rsp_data.tag = {{(DCACHE_CORE_TAG_WIDTH-DCACHE_TAG_WIDTH_BASE){1'b0}}, dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag}; 
            end 
        end 
    end else begin 
        assign dcache_bus_tmp_if[j].rsp_data.tag = dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_data.tag; 
    end 
    assign dcache_bus_if[i * DCACHE_CHANNELS + j].rsp_ready = dcache_bus_tmp_if[j].rsp_ready 
    /*verilator lint_on GENUNNAMED*/ ;
            end
        end
    end
    assign empty = (& per_block_empty);
endmodule
