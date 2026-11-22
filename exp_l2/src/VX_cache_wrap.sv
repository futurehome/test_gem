module VX_cache_wrap import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID    = "",
    parameter TAG_SEL_IDX           = 0,
    parameter NUM_REQS              = 4,       
    parameter MEM_PORTS             = 1,       
    parameter CACHE_SIZE            = 4096,    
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
    parameter PASSTHRU              = 0,       
    parameter CORE_OUT_BUF          = 3,       
    parameter MEM_OUT_BUF           = 3,       
    parameter IS_LLC                = 0,       
    parameter AMO_ENABLE            = 0        
 ) (
    input wire clk,
    input wire reset,
    VX_mem_bus_if     core_bus_if [NUM_REQS],
    VX_mem_bus_if    mem_bus_if [MEM_PORTS]
);
    localparam CACHE_MEM_TAG_WIDTH = 
        (UUID_WIDTH + $clog2(MSHR_SIZE) + $clog2(((NUM_BANKS + MEM_PORTS - 1) / (MEM_PORTS))));
    localparam BYPASS_TAG_WIDTH = 
        ($clog2(((NUM_REQS + MEM_PORTS - 1) / (MEM_PORTS))) + $clog2(SECTOR_SIZE / WORD_SIZE) + TAG_WIDTH);
    localparam NC_TAG_WIDTH = (((CACHE_MEM_TAG_WIDTH) > (BYPASS_TAG_WIDTH)) ? (CACHE_MEM_TAG_WIDTH) : (BYPASS_TAG_WIDTH)) + 1;
    localparam MEM_TAG_WIDTH = PASSTHRU ? BYPASS_TAG_WIDTH : (NC_ENABLE ? NC_TAG_WIDTH : CACHE_MEM_TAG_WIDTH);
    localparam BYPASS_ENABLE = (NC_ENABLE || PASSTHRU);
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH)
    ) core_bus_cache_if[NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (SECTOR_SIZE),
        .TAG_WIDTH (CACHE_MEM_TAG_WIDTH)
    ) mem_bus_cache_if[MEM_PORTS]();
    VX_mem_bus_if #(
        .DATA_SIZE (SECTOR_SIZE),
        .TAG_WIDTH (MEM_TAG_WIDTH)
    ) mem_bus_tmp_if[MEM_PORTS]();
    if (BYPASS_ENABLE) begin : g_bypass
        VX_cache_bypass #(
            .NUM_REQS          (NUM_REQS),
            .MEM_PORTS         (MEM_PORTS),
            .TAG_SEL_IDX       (TAG_SEL_IDX),
            .CACHE_ENABLE      (!PASSTHRU),
            .WORD_SIZE         (WORD_SIZE),
            .LINE_SIZE         (SECTOR_SIZE),
            .CORE_ADDR_WIDTH   ((32-$clog2(WORD_SIZE))),
            .CORE_TAG_WIDTH    (TAG_WIDTH),
            .MEM_ADDRW    ((32-$clog2(SECTOR_SIZE))),
            .MEM_TAG_IN_WIDTH  (CACHE_MEM_TAG_WIDTH),
            .CORE_OUT_BUF      (CORE_OUT_BUF),
            .MEM_OUT_BUF       (MEM_OUT_BUF)
        ) cache_bypass (
            .clk            (clk),
            .reset          (reset),
            .core_bus_in_if (core_bus_if),
            .core_bus_out_if(core_bus_cache_if),
            .mem_bus_in_if  (mem_bus_cache_if),
            .mem_bus_out_if (mem_bus_tmp_if)
        );
    end else begin : g_no_bypass
        for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_bus_cache_if
    assign core_bus_cache_if[i].req_valid  = core_bus_if[i].req_valid; 
    assign core_bus_cache_if[i].req_data   = core_bus_if[i].req_data; 
    assign core_bus_if[i].req_ready  = core_bus_cache_if[i].req_ready; 
    assign core_bus_if[i].rsp_valid  = core_bus_cache_if[i].rsp_valid; 
    assign core_bus_if[i].rsp_data   = core_bus_cache_if[i].rsp_data; 
    assign core_bus_cache_if[i].rsp_ready  = core_bus_if[i].rsp_ready;
        end
        for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_tmp_if
    assign mem_bus_tmp_if[i].req_valid  = mem_bus_cache_if[i].req_valid; 
    assign mem_bus_tmp_if[i].req_data   = mem_bus_cache_if[i].req_data; 
    assign mem_bus_cache_if[i].req_ready  = mem_bus_tmp_if[i].req_ready; 
    assign mem_bus_cache_if[i].rsp_valid  = mem_bus_tmp_if[i].rsp_valid; 
    assign mem_bus_cache_if[i].rsp_data   = mem_bus_tmp_if[i].rsp_data; 
    assign mem_bus_tmp_if[i].rsp_ready  = mem_bus_cache_if[i].rsp_ready;
        end
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_if
        if (WRITE_ENABLE) begin : g_we
    assign mem_bus_if[i].req_valid  = mem_bus_tmp_if[i].req_valid; 
    assign mem_bus_if[i].req_data   = mem_bus_tmp_if[i].req_data; 
    assign mem_bus_tmp_if[i].req_ready  = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[i].rsp_valid  = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[i].rsp_data   = mem_bus_if[i].rsp_data; 
    assign mem_bus_if[i].rsp_ready  = mem_bus_tmp_if[i].rsp_ready;
        end else begin : g_ro
    assign mem_bus_if[i].req_valid = mem_bus_tmp_if[i].req_valid; 
    assign mem_bus_if[i].req_data.rw = 0; 
    assign mem_bus_if[i].req_data.addr = mem_bus_tmp_if[i].req_data.addr; 
    assign mem_bus_if[i].req_data.data = '0; 
    assign mem_bus_if[i].req_data.byteen = '0; 
    assign mem_bus_if[i].req_data.attr = mem_bus_tmp_if[i].req_data.attr; 
    assign mem_bus_if[i].req_data.tag = mem_bus_tmp_if[i].req_data.tag; 
    assign mem_bus_tmp_if[i].req_ready = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[i].rsp_valid = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[i].rsp_data.data = mem_bus_if[i].rsp_data.data; 
    assign mem_bus_tmp_if[i].rsp_data.tag = mem_bus_if[i].rsp_data.tag; 
    assign mem_bus_if[i].rsp_ready = mem_bus_tmp_if[i].rsp_ready;
        end
    end
    if (PASSTHRU == 0) begin : g_cache
        VX_cache #(
            .INSTANCE_ID  (INSTANCE_ID),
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
            .TAG_WIDTH    (TAG_WIDTH),
            .CORE_OUT_BUF (BYPASS_ENABLE ? 1 : CORE_OUT_BUF),
            .MEM_OUT_BUF  (BYPASS_ENABLE ? 1 : MEM_OUT_BUF),
            .IS_LLC       (IS_LLC),
            .AMO_ENABLE   (AMO_ENABLE)
        ) cache (
            .clk            (clk),
            .reset          (reset),
            .core_bus_if    (core_bus_cache_if),
            .mem_bus_if     (mem_bus_cache_if)
        );
    end else begin : g_passthru
        for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_bus_cache_if
    assign core_bus_cache_if[i].req_ready = 0; 
    assign core_bus_cache_if[i].rsp_valid = 0; 
    assign core_bus_cache_if[i].rsp_data  = '0; 
        end
        for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_cache_if
    assign mem_bus_cache_if[i].req_valid = 0; 
    assign mem_bus_cache_if[i].req_data = '0; 
    assign mem_bus_cache_if[i].rsp_ready = 0;
        end
    end
endmodule
