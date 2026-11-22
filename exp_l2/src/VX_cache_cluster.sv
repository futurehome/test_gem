module VX_cache_cluster import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID    = "",
    parameter NUM_UNITS             = 1,
    parameter NUM_INPUTS            = 1,
    parameter TAG_SEL_IDX           = 0,
    parameter NUM_REQS              = 4,       
    parameter MEM_PORTS             = 1,       
    parameter CACHE_SIZE            = 32768,   
    parameter LINE_SIZE             = 64,      
    parameter NUM_BANKS             = 4,       
    parameter NUM_WAYS              = 4,       
    parameter WORD_SIZE             = 16,      
    parameter SECTOR_SIZE           = LINE_SIZE,  
    parameter CRSQ_SIZE             = 0,       
    parameter MSHR_SIZE             = 16,      
    parameter MRSQ_SIZE             = 4,       
    parameter MREQ_SIZE             = 0,       
    parameter LATENCY               = 2,       
    parameter WRITE_ENABLE          = 1,       
    parameter WRITEBACK             = 0,       
    parameter DIRTY_BYTES           = 0,       
    parameter REPL_POLICY           = 1,  
    parameter TAG_WIDTH             = UUID_WIDTH + 1,  
    parameter NC_ENABLE             = 0,       
    parameter CORE_OUT_BUF          = 3,       
    parameter MEM_OUT_BUF           = 3,       
    parameter IS_LLC                = 0,       
    parameter AMO_ENABLE            = 0        
 ) (
    input wire clk,
    input wire reset,
    VX_mem_bus_if     core_bus_if [NUM_INPUTS * NUM_REQS],
    VX_mem_bus_if    mem_bus_if [MEM_PORTS]
);
    localparam NUM_CACHES = (((NUM_UNITS) > 0) ? (NUM_UNITS) : 1);
    localparam PASSTHRU   = (NUM_UNITS == 0);
    localparam ARB_TAG_WIDTH = TAG_WIDTH + ((NUM_INPUTS > NUM_CACHES) ? $clog2(((NUM_INPUTS + NUM_CACHES - 1) / (NUM_CACHES))) : 0);
    localparam CACHE_MEM_TAG_WIDTH = 
        (UUID_WIDTH + $clog2(MSHR_SIZE) + $clog2(((NUM_BANKS + MEM_PORTS - 1) / (MEM_PORTS))));
    localparam BYPASS_TAG_WIDTH = 
        ($clog2(((NUM_REQS + MEM_PORTS - 1) / (MEM_PORTS))) + $clog2(SECTOR_SIZE / WORD_SIZE) + ARB_TAG_WIDTH);
    localparam NC_TAG_WIDTH = (((CACHE_MEM_TAG_WIDTH) > (BYPASS_TAG_WIDTH)) ? (CACHE_MEM_TAG_WIDTH) : (BYPASS_TAG_WIDTH)) + 1;
    localparam MEM_TAG_WIDTH = PASSTHRU ? BYPASS_TAG_WIDTH : (NC_ENABLE ? NC_TAG_WIDTH : CACHE_MEM_TAG_WIDTH);
    VX_mem_bus_if #(
        .DATA_SIZE (SECTOR_SIZE),
        .TAG_WIDTH (MEM_TAG_WIDTH)
    ) cache_mem_bus_if[NUM_CACHES * MEM_PORTS]();
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (ARB_TAG_WIDTH)
    ) arb_core_bus_if[NUM_CACHES * NUM_REQS]();
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_arb
        VX_mem_bus_if #(
            .DATA_SIZE (WORD_SIZE),
            .TAG_WIDTH (TAG_WIDTH)
        ) core_bus_tmp_if[NUM_INPUTS]();
        VX_mem_bus_if #(
            .DATA_SIZE (WORD_SIZE),
            .TAG_WIDTH (ARB_TAG_WIDTH)
        ) arb_core_bus_tmp_if[NUM_CACHES]();
        for (genvar j = 0; j < NUM_INPUTS; ++j) begin : g_core_bus_tmp_if
    assign core_bus_tmp_if[j].req_valid  = core_bus_if[j * NUM_REQS + i].req_valid; 
    assign core_bus_tmp_if[j].req_data   = core_bus_if[j * NUM_REQS + i].req_data; 
    assign core_bus_if[j * NUM_REQS + i].req_ready  = core_bus_tmp_if[j].req_ready; 
    assign core_bus_if[j * NUM_REQS + i].rsp_valid  = core_bus_tmp_if[j].rsp_valid; 
    assign core_bus_if[j * NUM_REQS + i].rsp_data   = core_bus_tmp_if[j].rsp_data; 
    assign core_bus_tmp_if[j].rsp_ready  = core_bus_if[j * NUM_REQS + i].rsp_ready;
        end
        VX_mem_bus_arb #(
            .NUM_INPUTS   (NUM_INPUTS),
            .NUM_OUTPUTS  (NUM_CACHES),
            .DATA_SIZE    (WORD_SIZE),
            .TAG_WIDTH    (TAG_WIDTH),
            .TAG_SEL_IDX  (TAG_SEL_IDX),
            .ARBITER      ("R"),
            .REQ_OUT_BUF  ((NUM_INPUTS != NUM_CACHES) ? 3 : 0),
            .RSP_OUT_BUF  ((NUM_INPUTS != NUM_CACHES) ? CORE_OUT_BUF : 0)
        ) core_arb (
            .clk        (clk),
            .reset      (reset),
            .bus_in_if  (core_bus_tmp_if),
            .bus_out_if (arb_core_bus_tmp_if)
        );
        for (genvar k = 0; k < NUM_CACHES; ++k) begin : g_arb_core_bus_if
    assign arb_core_bus_if[k * NUM_REQS + i].req_valid  = arb_core_bus_tmp_if[k].req_valid; 
    assign arb_core_bus_if[k * NUM_REQS + i].req_data   = arb_core_bus_tmp_if[k].req_data; 
    assign arb_core_bus_tmp_if[k].req_ready  = arb_core_bus_if[k * NUM_REQS + i].req_ready; 
    assign arb_core_bus_tmp_if[k].rsp_valid  = arb_core_bus_if[k * NUM_REQS + i].rsp_valid; 
    assign arb_core_bus_tmp_if[k].rsp_data   = arb_core_bus_if[k * NUM_REQS + i].rsp_data; 
    assign arb_core_bus_if[k * NUM_REQS + i].rsp_ready  = arb_core_bus_tmp_if[k].rsp_ready;
        end
    end
    for (genvar i = 0; i < NUM_CACHES; ++i) begin : g_cache_wrap
        VX_cache_wrap #(
            .INSTANCE_ID  (""),
            .CACHE_SIZE   (CACHE_SIZE),
            .LINE_SIZE    (LINE_SIZE),
            .NUM_BANKS    (NUM_BANKS),
            .NUM_WAYS     (NUM_WAYS),
            .WORD_SIZE    (WORD_SIZE),
            .SECTOR_SIZE  (SECTOR_SIZE),
            .NUM_REQS     (NUM_REQS),
            .MEM_PORTS    (MEM_PORTS),
            .WRITE_ENABLE (WRITE_ENABLE),
            .WRITEBACK    (WRITEBACK),
            .DIRTY_BYTES  (DIRTY_BYTES),
            .REPL_POLICY  (REPL_POLICY),
            .CRSQ_SIZE    (CRSQ_SIZE),
            .MSHR_SIZE    (MSHR_SIZE),
            .MRSQ_SIZE    (MRSQ_SIZE),
            .MREQ_SIZE    (MREQ_SIZE),
            .LATENCY      (LATENCY),
            .TAG_WIDTH    (ARB_TAG_WIDTH),
            .TAG_SEL_IDX  (TAG_SEL_IDX),
            .CORE_OUT_BUF ((NUM_INPUTS != NUM_CACHES) ? 2 : CORE_OUT_BUF),
            .MEM_OUT_BUF  ((NUM_CACHES > 1) ? 2 : MEM_OUT_BUF),
            .NC_ENABLE (NC_ENABLE),
            .PASSTHRU     (PASSTHRU),
            .IS_LLC       (IS_LLC),
            .AMO_ENABLE   (AMO_ENABLE)
        ) cache_wrap (
            .clk         (clk),
            .reset       (reset),
            .core_bus_if (arb_core_bus_if[i * NUM_REQS +: NUM_REQS]),
            .mem_bus_if  (cache_mem_bus_if[i * MEM_PORTS +: MEM_PORTS])
        );
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_if
        VX_mem_bus_if #(
            .DATA_SIZE (SECTOR_SIZE),
            .TAG_WIDTH (MEM_TAG_WIDTH)
        ) arb_core_bus_tmp_if[NUM_CACHES]();
        VX_mem_bus_if #(
            .DATA_SIZE (SECTOR_SIZE),
            .TAG_WIDTH (MEM_TAG_WIDTH + ((NUM_CACHES > 1) ? $clog2(((NUM_CACHES + 1 - 1) / (1))) : 0))
        ) mem_bus_tmp_if[1]();
        for (genvar j = 0; j < NUM_CACHES; ++j) begin : g_arb_core_bus_tmp_if
    assign arb_core_bus_tmp_if[j].req_valid  = cache_mem_bus_if[j * MEM_PORTS + i].req_valid; 
    assign arb_core_bus_tmp_if[j].req_data   = cache_mem_bus_if[j * MEM_PORTS + i].req_data; 
    assign cache_mem_bus_if[j * MEM_PORTS + i].req_ready  = arb_core_bus_tmp_if[j].req_ready; 
    assign cache_mem_bus_if[j * MEM_PORTS + i].rsp_valid  = arb_core_bus_tmp_if[j].rsp_valid; 
    assign cache_mem_bus_if[j * MEM_PORTS + i].rsp_data   = arb_core_bus_tmp_if[j].rsp_data; 
    assign arb_core_bus_tmp_if[j].rsp_ready  = cache_mem_bus_if[j * MEM_PORTS + i].rsp_ready;
        end
        VX_mem_bus_arb #(
            .NUM_INPUTS  (NUM_CACHES),
            .NUM_OUTPUTS (1),
            .DATA_SIZE   (SECTOR_SIZE),
            .TAG_WIDTH   (MEM_TAG_WIDTH),
            .TAG_SEL_IDX (TAG_SEL_IDX),
            .ARBITER     ("R"),
            .REQ_OUT_BUF ((NUM_CACHES > 1) ? MEM_OUT_BUF : 0),
            .RSP_OUT_BUF ((NUM_CACHES > 1) ? 3 : 0)
        ) mem_arb (
            .clk        (clk),
            .reset      (reset),
            .bus_in_if  (arb_core_bus_tmp_if),
            .bus_out_if (mem_bus_tmp_if)
        );
        if (WRITE_ENABLE) begin : g_we
    assign mem_bus_if[i].req_valid  = mem_bus_tmp_if[0].req_valid; 
    assign mem_bus_if[i].req_data   = mem_bus_tmp_if[0].req_data; 
    assign mem_bus_tmp_if[0].req_ready  = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[0].rsp_valid  = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[0].rsp_data   = mem_bus_if[i].rsp_data; 
    assign mem_bus_if[i].rsp_ready  = mem_bus_tmp_if[0].rsp_ready;
        end else begin : g_ro
    assign mem_bus_if[i].req_valid = mem_bus_tmp_if[0].req_valid; 
    assign mem_bus_if[i].req_data.rw = 0; 
    assign mem_bus_if[i].req_data.addr = mem_bus_tmp_if[0].req_data.addr; 
    assign mem_bus_if[i].req_data.data = '0; 
    assign mem_bus_if[i].req_data.byteen = '0; 
    assign mem_bus_if[i].req_data.attr = mem_bus_tmp_if[0].req_data.attr; 
    assign mem_bus_if[i].req_data.tag = mem_bus_tmp_if[0].req_data.tag; 
    assign mem_bus_tmp_if[0].req_ready = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[0].rsp_valid = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[0].rsp_data.data = mem_bus_if[i].rsp_data.data; 
    assign mem_bus_tmp_if[0].rsp_data.tag = mem_bus_if[i].rsp_data.tag; 
    assign mem_bus_if[i].rsp_ready = mem_bus_tmp_if[0].rsp_ready;
        end
    end
endmodule
