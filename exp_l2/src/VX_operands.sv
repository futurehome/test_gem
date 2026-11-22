module VX_operands import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter ISSUE_ID  = 0
) (
    input wire              clk,
    input wire              reset,
    VX_writeback_if   writeback_if,
    VX_scoreboard_if  scoreboard_if,
    VX_operands_if   operands_if
);
    localparam OUT_DATAW = $bits(operands_t);
    localparam OUT_ARB_STICKY = (1 != 1) && (SIMD_COUNT != 1);
    VX_operands_if per_opc_operands_if[1]();
    wire [NUM_OPCS_W-1:0] sb_opc, wb_opc;
    if (1 != 1) begin : g_wis_opc
        assign sb_opc = scoreboard_if.data.wis[NUM_OPCS_W-1:0];
        assign wb_opc = writeback_if.data.wis[NUM_OPCS_W-1:0];
    end else begin : g_wis_opc
        assign sb_opc = 0;
        assign wb_opc = 0;
    end
    wire [1-1:0] scoreboard_ready_in;
    assign scoreboard_if.ready = scoreboard_ready_in[sb_opc];
    for (genvar i = 0; i < 1; i++) begin : g_collectors
        VX_scoreboard_if opc_scoreboard_if();
        assign opc_scoreboard_if.valid = scoreboard_if.valid && (sb_opc == i);
        assign opc_scoreboard_if.data  = scoreboard_if.data;
        assign scoreboard_ready_in[i]  = opc_scoreboard_if.ready;
        VX_writeback_if opc_writeback_if();
        assign opc_writeback_if.valid = writeback_if.valid && writeback_if.data.wb && (wb_opc == i);
        assign opc_writeback_if.data  = writeback_if.data;
        VX_opc_unit #(
            .INSTANCE_ID  (""),
            .NUM_BANKS    (4),
            .OUT_BUF      (3)
        ) opc_unit (
            .clk          (clk),
            .reset        (reset),
            .writeback_if (opc_writeback_if),
            .scoreboard_if(opc_scoreboard_if),
            .operands_if  (per_opc_operands_if[i])
        );
    end
    wire [(1)-1:0] per_opc_operands_valid; 
    wire [(1)-1:0][(OUT_DATAW)-1:0] per_opc_operands_data; 
    wire [(1)-1:0] per_opc_operands_ready; 
    /*verilator lint_off GENUNNAMED*/  
    for (genvar i = 0; i < (1); ++i) begin 
        assign per_opc_operands_valid[i] = per_opc_operands_if[i].valid; 
        assign per_opc_operands_data[i] = per_opc_operands_if[i].data; 
        assign per_opc_operands_if[i].ready = per_opc_operands_ready[i]; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
    VX_stream_arb #(
        .NUM_INPUTS  (1),
        .NUM_OUTPUTS (1),
        .DATAW       (OUT_DATAW),
        .ARBITER     ("R"),
        .STICKY      (OUT_ARB_STICKY),
        .OUT_BUF     ((1 > 1) ? 3 : 0)
    ) output_arb (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (per_opc_operands_valid),
        .data_in   (per_opc_operands_data),
        .ready_in  (per_opc_operands_ready),
        .valid_out (operands_if.valid),
        .data_out  (operands_if.data),
        .ready_out (operands_if.ready),
        . sel_out ()
    );
endmodule
