module VX_mem_bus_slice import VX_gpu_pkg::*; #(
    parameter DATA_SIZE   = 1,
    parameter TAG_WIDTH   = 1,
    parameter REQ_OUT_BUF = 0,
    parameter RSP_OUT_BUF = 0,
    parameter ADDR_WIDTH  = (32 - $clog2(DATA_SIZE)),
    parameter ATTR_WIDTH  = MEM_ATTR_WIDTH
) (
    input wire              clk,
    input wire              reset,
    VX_mem_bus_if     bus_in_if,
    VX_mem_bus_if    bus_out_if
);
    localparam DATA_WIDTH = (8 * DATA_SIZE);
    localparam REQ_DATAW  = 1 + ADDR_WIDTH + DATA_WIDTH + DATA_SIZE + ATTR_WIDTH + TAG_WIDTH;
    localparam RSP_DATAW  = DATA_WIDTH + TAG_WIDTH;
    wire [REQ_DATAW-1:0] req_data_in = bus_in_if.req_data;
    wire [REQ_DATAW-1:0] req_data_out;
    VX_elastic_buffer #(
        .DATAW   (REQ_DATAW),
        .SIZE    ((((REQ_OUT_BUF & 7) < (2)) ? (REQ_OUT_BUF & 7) : (2))),
        .OUT_REG ((((REQ_OUT_BUF & 7) < 2) ? (REQ_OUT_BUF & 7) : ((REQ_OUT_BUF & 7) - 2))),
        .LUTRAM  (((REQ_OUT_BUF & 8) != 0))
    ) req_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (bus_in_if.req_valid),
        .ready_in  (bus_in_if.req_ready),
        .data_in   (req_data_in),
        .data_out  (req_data_out),
        .valid_out (bus_out_if.req_valid),
        .ready_out (bus_out_if.req_ready)
    );
    assign bus_out_if.req_data = req_data_out;
    wire [RSP_DATAW-1:0] rsp_data_in = bus_out_if.rsp_data;
    wire [RSP_DATAW-1:0] rsp_data_out;
    VX_elastic_buffer #(
        .DATAW   (RSP_DATAW),
        .SIZE    ((((RSP_OUT_BUF & 7) < (2)) ? (RSP_OUT_BUF & 7) : (2))),
        .OUT_REG ((((RSP_OUT_BUF & 7) < 2) ? (RSP_OUT_BUF & 7) : ((RSP_OUT_BUF & 7) - 2))),
        .LUTRAM  (((RSP_OUT_BUF & 8) != 0))
    ) rsp_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (bus_out_if.rsp_valid),
        .ready_in  (bus_out_if.rsp_ready),
        .data_in   (rsp_data_in),
        .data_out  (rsp_data_out),
        .valid_out (bus_in_if.rsp_valid),
        .ready_out (bus_in_if.rsp_ready)
    );
    assign bus_in_if.rsp_data = rsp_data_out;
endmodule
