module VX_issue import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_decode_if      decode_if,
    VX_writeback_if   writeback_if [1],
    VX_dispatch_if   dispatch_if [NUM_EX_UNITS * 1],
    VX_issue_sched_if issue_sched_if [1]
);
    wire [ISSUE_ISW_W-1:0] decode_isw = wid_to_isw(decode_if.data.wid);
    wire [1-1:0] decode_ready_in;
    assign decode_if.ready = decode_ready_in[decode_isw];
    ;
    wire [1-1:0] issued_warps;
    wire [1-1:0][ISSUE_WIS_W-1:0] issued_warp_wis;
    for (genvar issue_id = 0; issue_id < 1; ++issue_id) begin : g_slices
        VX_dispatch_if per_issue_dispatch_if[NUM_EX_UNITS]();
        VX_decode_if slice_decode_if();
        assign slice_decode_if.valid = decode_if.valid && (decode_isw == issue_id);
        assign slice_decode_if.data  = decode_if.data;
        assign decode_ready_in[issue_id] = slice_decode_if.ready;
        for (genvar w = 0; w < PER_ISSUE_WARPS; ++w) begin : g_ibuf_pop
            assign decode_if.ibuf_pop[wis_to_wid(ISSUE_WIS_W'(w), ISSUE_ISW_W'(issue_id))] = slice_decode_if.ibuf_pop[w];
        end
        VX_issue_slice #(
            .INSTANCE_ID (""),
            .ISSUE_ID (issue_id)
        ) issue_slice (
            .clk          (clk),
            .reset        (reset),
            .decode_if    (slice_decode_if),
            .writeback_if (writeback_if[issue_id]),
            .dispatch_if  (per_issue_dispatch_if),
            .warp_issued  (issued_warps[issue_id]),
            .warp_issued_wis(issued_warp_wis[issue_id])
        );
        for (genvar ex_id = 0; ex_id < NUM_EX_UNITS; ++ex_id) begin : g_dispatch_if
    assign dispatch_if[ex_id * 1 + issue_id].valid = per_issue_dispatch_if[ex_id].valid; 
    assign dispatch_if[ex_id * 1 + issue_id].data  = per_issue_dispatch_if[ex_id].data; 
    assign per_issue_dispatch_if[ex_id].ready = dispatch_if[ex_id * 1 + issue_id].ready;
        end
     end
    for (genvar i = 0; i < 1; ++i) begin : g_issue_sched
        logic issued_r;
        logic [ISSUE_WIS_W-1:0] issued_wis_r;
    VX_pipe_register #( 
        .DATAW  ($bits(issued_r)), 
        .RESETW ($bits(issued_r)), 
        .DEPTH  (1) 
    ) __buffer_exisr ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (issued_warps[i]), 
        .data_out (issued_r) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(issued_wis_r)), 
        .RESETW ($bits(issued_wis_r)), 
        .DEPTH  (1) 
    ) __buffer_exiwr ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (issued_warp_wis[i]), 
        .data_out (issued_wis_r) 
    );
        assign issue_sched_if[i].valid = issued_r;
        assign issue_sched_if[i].wis   = issued_wis_r;
    end
endmodule
