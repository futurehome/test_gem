module VX_fetch import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input  wire             clk,
    input  wire             reset,
    VX_mem_bus_if    icache_bus_if,
    VX_schedule_if    schedule_if,
    VX_fetch_if      fetch_if
);
    wire icache_req_valid;
    wire icache_req_ready;
    wire [ICACHE_ADDR_WIDTH-1:0] icache_req_addr;
    wire [ICACHE_FETCH_TAG_WIDTH-1:0] icache_req_tag;
    wire [NW_WIDTH-1:0]          icache_req_wid;
    wire [UUID_WIDTH-1:0]        icache_req_uuid;
    wire [UUID_WIDTH-1:0]   rsp_uuid;
    wire [PC_BITS-1:0]      rsp_PC;
    wire [4-1:0] rsp_tmask;
    wire [NW_WIDTH-1:0]     req_tag;
    wire [NW_WIDTH-1:0]     rsp_tag;
    wire [NCTA_WIDTH-1:0]   rsp_cta_id;
    wire icache_req_fire = icache_req_valid && icache_req_ready;
    assign req_tag = schedule_if.data.wid;
    assign {rsp_uuid, rsp_tag} = icache_bus_if.rsp_data.tag;
    VX_dp_ram #(
        .DATAW (PC_BITS + 4 + NCTA_WIDTH),
        .SIZE  (4),
        .RDW_MODE ("R"),
        .LUTRAM (1)
    ) tag_store (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (icache_req_fire),
        .wren  (1'b1),
        .waddr (req_tag),
        .wdata ({schedule_if.data.PC, schedule_if.data.tmask, schedule_if.data.cta_id}),
        .raddr (rsp_tag),
        .rdata ({rsp_PC, rsp_tmask, rsp_cta_id})
    );
    assign icache_req_valid = schedule_if.valid;
    assign icache_req_addr  = schedule_if.data.PC[2-(32-PC_BITS) +: ICACHE_ADDR_WIDTH];
    assign icache_req_wid   = schedule_if.data.wid;
    assign icache_req_uuid  = schedule_if.data.uuid;
    assign icache_req_tag   = {icache_req_uuid, icache_req_wid};
    assign schedule_if.ibuf_pop = fetch_if.ibuf_pop;
    assign schedule_if.ready = icache_req_ready;
    assign fetch_if.valid       = icache_bus_if.rsp_valid;
    assign fetch_if.data.tmask  = rsp_tmask;
    assign fetch_if.data.wid    = rsp_tag;
    assign fetch_if.data.cta_id = rsp_cta_id;
    assign fetch_if.data.PC     = rsp_PC;
    assign fetch_if.data.instr  = icache_bus_if.rsp_data.data;
    assign fetch_if.data.uuid   = rsp_uuid;
    assign icache_bus_if.rsp_ready = fetch_if.ready;
    VX_elastic_buffer #(
        .DATAW   (ICACHE_ADDR_WIDTH + ICACHE_FETCH_TAG_WIDTH),
        .SIZE    (2),
        .OUT_REG (1)  
    ) req_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (icache_req_valid),
        .ready_in  (icache_req_ready),
        .data_in   ({icache_req_addr, icache_req_tag}),
        .data_out  ({icache_bus_if.req_data.addr, icache_bus_if.req_data.tag}),
        .valid_out (icache_bus_if.req_valid),
        .ready_out (icache_bus_if.req_ready)
    );
    assign icache_bus_if.req_data.attr   = '0;
    assign icache_bus_if.req_data.rw     = 1'b0;
    assign icache_bus_if.req_data.byteen = '1;
    assign icache_bus_if.req_data.data   = '0;
endmodule
