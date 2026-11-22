module VX_gbar_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire clk,
    input wire reset,
    VX_gbar_bus_if gbar_bus_if
);
    reg [8-1:0][1-1:0] barrier_masks;
    wire [$clog2(1+1)-1:0] active_barrier_count;
    wire [NB_WIDTH-1:0] req_id = gbar_bus_if.req_data.id;
    wire [1-1:0] curr_barrier_mask = barrier_masks[req_id];
    VX_popcount #( 
        .N ($bits(curr_barrier_mask)), 
        .MODEL (1) 
    ) __pop_count_ex0 ( 
        .data_in  (curr_barrier_mask), 
        .data_out (active_barrier_count) 
    );
    reg rsp_valid;
    reg [NB_WIDTH-1:0] rsp_bar_id;
    wire req_file  = gbar_bus_if.req_valid && gbar_bus_if.req_ready;
    wire rsp_fire  = gbar_bus_if.rsp_valid && gbar_bus_if.rsp_ready;
    wire rsp_stall = gbar_bus_if.rsp_valid && ~gbar_bus_if.rsp_ready;
    always @(posedge clk) begin
        if (reset) begin
            barrier_masks <= '0;
            rsp_valid <= 0;
        end else begin
            if (rsp_fire) begin
                rsp_valid <= 0;
            end
            if (req_file) begin
                if (active_barrier_count[NC_WIDTH-1:0] == gbar_bus_if.req_data.size_m1) begin
                    barrier_masks[req_id] <= '0;
                    rsp_valid  <= 1;
                    rsp_bar_id <= req_id;
                end else begin
                    barrier_masks[req_id][gbar_bus_if.req_data.core_id] <= 1;
                end
            end
        end
    end
    assign gbar_bus_if.req_ready = ~rsp_stall;
    assign gbar_bus_if.rsp_valid = rsp_valid;
    assign gbar_bus_if.rsp_data.id = rsp_bar_id;
endmodule
