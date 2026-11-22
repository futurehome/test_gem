module VX_dispatcher import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter ISSUE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_operands_if    operands_if,
    output wire [NUM_EX_UNITS-1:0] fu_release,
    VX_dispatch_if   dispatch_if [NUM_EX_UNITS]
);
    localparam OUT_DATAW = $bits(dispatch_t);
    wire [NUM_EX_UNITS-1:0] operands_ready_in;
    assign operands_if.ready = operands_ready_in[operands_if.data.ex_type];
    for (genvar i = 0; i < NUM_EX_UNITS; ++i) begin : g_fu_release
        assign fu_release[i] = dispatch_if[i].valid && dispatch_if[i].ready;
    end
    for (genvar i = 0; i < NUM_EX_UNITS; ++i) begin : g_buffers
        VX_elastic_buffer #(
            .DATAW   (OUT_DATAW),
            .SIZE    (DISPATCH_QSIZE),
            .OUT_REG (1)
        ) buffer (
            .clk        (clk),
            .reset      (reset),
            .valid_in   (operands_if.valid && (operands_if.data.ex_type == EX_BITS'(i))),
            .ready_in   (operands_ready_in[i]),
            .data_in    ({
                operands_if.data.uuid,
                operands_if.data.wis,
                operands_if.data.cta_id,
                operands_if.data.sid,
                operands_if.data.tmask,
                operands_if.data.PC,
                operands_if.data.wb,
                operands_if.data.wr_xregs,
                operands_if.data.rd,
                operands_if.data.bytesel,
                operands_if.data.op_type,
                operands_if.data.op_args,
                operands_if.data.rs1_data,
                operands_if.data.rs2_data,
                operands_if.data.rs3_data,
                operands_if.data.sop,
                operands_if.data.eop
            }),
            .data_out   (dispatch_if[i].data),
            .valid_out  (dispatch_if[i].valid),
            .ready_out  (dispatch_if[i].ready)
        );
    end
endmodule
