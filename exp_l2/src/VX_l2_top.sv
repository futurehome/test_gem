module VX_l2_top import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID    = "",
    parameter NUM_REQS              = L2_NUM_REQS,
    parameter MEM_PORTS             = L2_MEM_PORTS,
    parameter CACHE_SIZE            = 1048576,
    parameter LINE_SIZE             = 128,
    parameter SECTOR_SIZE           = 64,
    parameter NUM_BANKS             = 1,
    parameter NUM_WAYS              = 8,
    parameter WORD_SIZE             = L2_WORD_SIZE,
    parameter CRSQ_SIZE             = 0,
    parameter MSHR_SIZE             = 16,
    parameter MRSQ_SIZE             = 4,
    parameter MREQ_SIZE             = 0,
    parameter WRITE_ENABLE          = 1,
    parameter WRITEBACK             = 1,
    parameter DIRTY_BYTES           = 0,
    parameter LATENCY               = 4,
    parameter TAG_WIDTH             = L2_TAG_WIDTH,
    parameter CORE_OUT_BUF          = 3,
    parameter AMO_ENABLE            = 0,
    parameter IS_LLC                = L2_IS_LLC,
    parameter MEM_OUT_BUF           = 3,
    parameter MEM_TAG_WIDTH         = 
        (UUID_WIDTH + $clog2(MSHR_SIZE) + $clog2(((NUM_BANKS + MEM_PORTS - 1) / (MEM_PORTS))))
 ) (
    input wire clk,
    input wire reset,
    input  wire                     core_req_valid [NUM_REQS],
    input  wire                     core_req_rw [NUM_REQS],
    input  wire[WORD_SIZE-1:0]      core_req_byteen [NUM_REQS],
    input  wire[(32-$clog2(WORD_SIZE))-1:0] core_req_addr [NUM_REQS],
    input  wire[MEM_ATTR_WIDTH-1:0] core_req_attr [NUM_REQS],
    input  wire[(8 * WORD_SIZE)-1:0] core_req_data [NUM_REQS],
    input  wire[TAG_WIDTH-1:0]      core_req_tag [NUM_REQS],
    output wire                     core_req_ready [NUM_REQS],
    output wire                     core_rsp_valid [NUM_REQS],
    output wire[(8 * WORD_SIZE)-1:0] core_rsp_data [NUM_REQS],
    output wire[TAG_WIDTH-1:0]      core_rsp_tag [NUM_REQS],
    input  wire                     core_rsp_ready [NUM_REQS],
    output wire                     mem_req_valid [MEM_PORTS],
    output wire                     mem_req_rw [MEM_PORTS],
    output wire [SECTOR_SIZE-1:0]   mem_req_byteen [MEM_PORTS],
    output wire [(32-$clog2(SECTOR_SIZE))-1:0] mem_req_addr [MEM_PORTS],
    output wire [(8 * SECTOR_SIZE)-1:0] mem_req_data [MEM_PORTS],
    output wire [MEM_TAG_WIDTH-1:0] mem_req_tag [MEM_PORTS],
    input  wire                     mem_req_ready [MEM_PORTS],
    input  wire                     mem_rsp_valid [MEM_PORTS],
    input  wire [(8 * SECTOR_SIZE)-1:0] mem_rsp_data [MEM_PORTS],
    input  wire [MEM_TAG_WIDTH-1:0] mem_rsp_tag [MEM_PORTS],
    output wire                     mem_rsp_ready [MEM_PORTS]
);
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH)
    ) core_bus_if[NUM_REQS]();
    VX_mem_bus_if #(
        .DATA_SIZE (SECTOR_SIZE),
        .TAG_WIDTH (MEM_TAG_WIDTH)
    ) mem_bus_if[MEM_PORTS]();
    for (genvar i = 0; i < NUM_REQS; ++i) begin
        assign core_bus_if[i].req_valid = core_req_valid[i];
        assign core_bus_if[i].req_data.rw = core_req_rw[i];
        assign core_bus_if[i].req_data.byteen = core_req_byteen[i];
        assign core_bus_if[i].req_data.addr = core_req_addr[i];
        assign core_bus_if[i].req_data.attr = core_req_attr[i];
        assign core_bus_if[i].req_data.data = core_req_data[i];
        assign core_bus_if[i].req_data.tag = core_req_tag[i];
        assign core_req_ready[i] = core_bus_if[i].req_ready;
    end
    for (genvar i = 0; i < NUM_REQS; ++i) begin
        assign core_rsp_valid[i]= core_bus_if[i].rsp_valid;
        assign core_rsp_data[i] = core_bus_if[i].rsp_data.data;
        assign core_rsp_tag[i]  = core_bus_if[i].rsp_data.tag;
        assign core_bus_if[i].rsp_ready = core_rsp_ready[i];
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin
        assign mem_req_valid[i] = mem_bus_if[i].req_valid;
        assign mem_req_rw[i]  = mem_bus_if[i].req_data.rw;
        assign mem_req_byteen[i]= mem_bus_if[i].req_data.byteen;
        assign mem_req_addr[i] = mem_bus_if[i].req_data.addr;
        assign mem_req_data[i] = mem_bus_if[i].req_data.data;
        assign mem_req_tag[i] = mem_bus_if[i].req_data.tag;
        assign mem_bus_if[i].req_ready = mem_req_ready[i];
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin
        assign mem_bus_if[i].rsp_valid = mem_rsp_valid[i];
        assign mem_bus_if[i].rsp_data.data = mem_rsp_data[i];
        assign mem_bus_if[i].rsp_data.tag = mem_rsp_tag[i];
        assign mem_rsp_ready[i] = mem_bus_if[i].rsp_ready;
    end
    VX_cache_wrap #(
        .INSTANCE_ID    (INSTANCE_ID),
        .CACHE_SIZE     (CACHE_SIZE),
        .LINE_SIZE      (LINE_SIZE),
        .SECTOR_SIZE    (SECTOR_SIZE),
        .NUM_BANKS      (NUM_BANKS),
        .NUM_WAYS       (NUM_WAYS),
        .WORD_SIZE      (WORD_SIZE),
        .NUM_REQS       (NUM_REQS),
        .MEM_PORTS      (MEM_PORTS),
        .CRSQ_SIZE      (CRSQ_SIZE),
        .MSHR_SIZE      (MSHR_SIZE),
        .MRSQ_SIZE      (MRSQ_SIZE),
        .MREQ_SIZE      (MREQ_SIZE),
        .LATENCY        (LATENCY),
        .TAG_WIDTH      (TAG_WIDTH),
        .WRITE_ENABLE   (WRITE_ENABLE),
        .WRITEBACK      (WRITEBACK),
        .DIRTY_BYTES    (DIRTY_BYTES),
        .AMO_ENABLE     (AMO_ENABLE),
        .IS_LLC         (IS_LLC),
        .CORE_OUT_BUF   (CORE_OUT_BUF),
        .MEM_OUT_BUF    (MEM_OUT_BUF)
    ) cache (
        .clk            (clk),
        .reset          (reset),
        .core_bus_if    (core_bus_if),
        .mem_bus_if     (mem_bus_if)
    );
endmodule
