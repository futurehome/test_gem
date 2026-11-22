module VX_issue_slice import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter ISSUE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_decode_if      decode_if,
    VX_writeback_if   writeback_if,
    VX_dispatch_if   dispatch_if [NUM_EX_UNITS],
    output wire             warp_issued,
    output wire [ISSUE_WIS_W-1:0] warp_issued_wis
);
    VX_ibuffer_if ibuffer_if [PER_ISSUE_WARPS]();
    VX_scoreboard_if scoreboard_if();
    VX_operands_if operands_if();
    wire [NUM_EX_UNITS-1:0] fu_release;
    VX_ibuffer #(
        .INSTANCE_ID (""),
        .ISSUE_ID (ISSUE_ID)
    ) ibuffer (
        .clk            (clk),
        .reset          (reset),
        .decode_if      (decode_if),
        .ibuffer_if     (ibuffer_if)
    );
    VX_scoreboard #(
        .INSTANCE_ID (""),
        .ISSUE_ID (ISSUE_ID)
    ) scoreboard (
        .clk            (clk),
        .reset          (reset),
        .fu_release     (fu_release),
        .writeback_if   (writeback_if),
        .ibuffer_if     (ibuffer_if),
        .scoreboard_if  (scoreboard_if)
    );
    VX_operands #(
        .INSTANCE_ID (""),
        .ISSUE_ID (ISSUE_ID)
    ) operands (
        .clk            (clk),
        .reset          (reset),
        .writeback_if   (writeback_if),
        .scoreboard_if  (scoreboard_if),
        .operands_if    (operands_if)
    );
    VX_dispatcher #(
        .INSTANCE_ID (""),
        .ISSUE_ID (ISSUE_ID)
    ) dispatcher (
        .clk            (clk),
        .reset          (reset),
        .operands_if    (operands_if),
        .fu_release     (fu_release),
        .dispatch_if    (dispatch_if)
    );
    wire scoreboard_fire = scoreboard_if.valid && scoreboard_if.ready;
    assign warp_issued     = scoreboard_fire;
    assign warp_issued_wis = scoreboard_if.data.wis;
endmodule
