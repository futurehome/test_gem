module VX_graphics import VX_gpu_pkg::*
; #(
    parameter CLUSTER_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_dcr_bus_if     dcr_bus_if,
    VX_dcr_flush_if   cluster_flush_if,
    output wire             busy
);
    localparam NUM_DCR_REQS = 0 * 1
                            + 0 * 1;
    VX_dcr_bus_if per_unit_dcr_bus_if [(((NUM_DCR_REQS) > 0) ? (NUM_DCR_REQS) : 1)] ();
    VX_dcr_arb #(
        .NUM_REQS    (NUM_DCR_REQS),
        .REQ_OUT_BUF ((NUM_DCR_REQS > 1) ? 1 : 0)
    ) dcr_unit_arb (
        .clk        (clk),
        .reset      (reset),
        .bus_in_if  (dcr_bus_if),
        .bus_out_if (per_unit_dcr_bus_if)
    );
    wire rcache_flush_done;
    wire ocache_flush_done;
    assign rcache_flush_done = 1'b1;
    assign ocache_flush_done = 1'b1;
    assign cluster_flush_if.done = rcache_flush_done & ocache_flush_done;
    wire raster_busy_any = 1'b0;
    wire om_busy_any = 1'b0;
    assign busy = raster_busy_any || om_busy_any;
endmodule
