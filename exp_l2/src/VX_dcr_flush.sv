module VX_dcr_flush import VX_gpu_pkg::*; #(
    parameter WORD_SIZE = 4,
    parameter TAG_WIDTH = 1,     
    parameter REQ_OUT_BUF = 0,   
    parameter RSP_OUT_BUF = 0    
) (
    input wire clk,
    input wire reset,
    VX_dcr_flush_if  dcr_flush_if,
    VX_mem_bus_if    core_bus_if,    
    VX_mem_bus_if   cache_bus_if    
);
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH)
    ) flush_bus_if();
    reg flush_inflight_r;
    reg flush_done_r;
    wire flush_req_fire = flush_bus_if.req_valid && flush_bus_if.req_ready;
    always @(posedge clk) begin
        if (reset) begin
            flush_inflight_r <= 1'b0;
            flush_done_r     <= 1'b0;
        end else if (!dcr_flush_if.req) begin
            flush_inflight_r <= 1'b0;
            flush_done_r     <= 1'b0;
        end else begin
            if (flush_req_fire) begin
                flush_inflight_r <= 1'b1;
            end else if (flush_bus_if.rsp_valid) begin
                flush_inflight_r <= 1'b0;
            end
            if (flush_bus_if.rsp_valid) begin
                flush_done_r <= 1'b1;
            end
        end
    end
    assign flush_bus_if.req_valid = dcr_flush_if.req && !flush_inflight_r && !flush_done_r;
    assign flush_bus_if.req_data  = '{
        rw:      1'b0,
        addr:    '0,
        data:    '0,
        byteen:  '0,
        attr:    MEM_ATTR_WIDTH'(1 << MEM_ATTR_FLUSH_OFFS),
        tag:     '0
    };
    assign dcr_flush_if.done      = flush_done_r;
    assign flush_bus_if.rsp_ready = 1'b1;
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH)
    ) dcache_arb_in_if[2]();
    assign dcache_arb_in_if[0].req_valid  = core_bus_if.req_valid; 
    assign dcache_arb_in_if[0].req_data   = core_bus_if.req_data; 
    assign core_bus_if.req_ready  = dcache_arb_in_if[0].req_ready; 
    assign core_bus_if.rsp_valid  = dcache_arb_in_if[0].rsp_valid; 
    assign core_bus_if.rsp_data   = dcache_arb_in_if[0].rsp_data; 
    assign dcache_arb_in_if[0].rsp_ready  = core_bus_if.rsp_ready;
    assign dcache_arb_in_if[1].req_valid  = flush_bus_if.req_valid; 
    assign dcache_arb_in_if[1].req_data   = flush_bus_if.req_data; 
    assign flush_bus_if.req_ready  = dcache_arb_in_if[1].req_ready; 
    assign flush_bus_if.rsp_valid  = dcache_arb_in_if[1].rsp_valid; 
    assign flush_bus_if.rsp_data   = dcache_arb_in_if[1].rsp_data; 
    assign dcache_arb_in_if[1].rsp_ready  = flush_bus_if.rsp_ready;
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH + 1)
    ) dcache_arb_out_if[1]();
    VX_mem_bus_arb #(
        .NUM_INPUTS  (2),
        .NUM_OUTPUTS (1),
        .DATA_SIZE   (WORD_SIZE),
        .TAG_WIDTH   (TAG_WIDTH),
        .TAG_SEL_IDX (0),
        .ARBITER     ("P"),
        .STICKY      (1),
        .REQ_OUT_BUF (REQ_OUT_BUF),
        .RSP_OUT_BUF (RSP_OUT_BUF)
    ) dcache_flush_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (dcache_arb_in_if),
        .bus_out_if (dcache_arb_out_if)
    );
    assign cache_bus_if.req_valid  = dcache_arb_out_if[0].req_valid; 
    assign cache_bus_if.req_data   = dcache_arb_out_if[0].req_data; 
    assign dcache_arb_out_if[0].req_ready  = cache_bus_if.req_ready; 
    assign dcache_arb_out_if[0].rsp_valid  = cache_bus_if.rsp_valid; 
    assign dcache_arb_out_if[0].rsp_data   = cache_bus_if.rsp_data; 
    assign cache_bus_if.rsp_ready  = dcache_arb_out_if[0].rsp_ready;
endmodule
