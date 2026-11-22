module VX_ibuffer import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter ISSUE_ID = 0
) (
    input wire          clk,
    input wire          reset,
    VX_decode_if  decode_if,
    VX_ibuffer_if ibuffer_if [PER_ISSUE_WARPS]
);
    localparam OUT_DATAW = $bits(ibuffer_t);
    wire [ISSUE_WIS_W-1:0] decode_wis = wid_to_wis(decode_if.data.wid);
    wire [PER_ISSUE_WARPS-1:0] ibuf_ready_in;
    assign decode_if.ready = ibuf_ready_in[decode_wis];
    for (genvar w = 0; w < PER_ISSUE_WARPS; ++w) begin : g_bufs
        VX_ibuffer_if ibuffer_tmp_if();
        VX_elastic_buffer #(
            .DATAW   (OUT_DATAW),
            .SIZE    (4),
            .OUT_REG (1)
        ) instr_buf (
            .clk      (clk),
            .reset    (reset),
            .valid_in (decode_if.valid && decode_wis == ISSUE_WIS_W'(w)),
            .data_in  ({
                decode_if.data.uuid,
                decode_if.data.wid,
                decode_if.data.cta_id,
                decode_if.data.tmask,
                decode_if.data.PC,
                decode_if.data.ex_type,
                decode_if.data.op_type,
                decode_if.data.op_args,
                decode_if.data.wb,
                decode_if.data.rd_xregs,
                decode_if.data.wr_xregs,
                decode_if.data.used_rs,
                decode_if.data.rd,
                decode_if.data.bytesel,
                decode_if.data.rs1,
                decode_if.data.rs2,
                decode_if.data.rs3,
                1'b1,  
                1'b1   
            }),
            .ready_in (ibuf_ready_in[w]),
            .valid_out(ibuffer_tmp_if.valid),
            .data_out (ibuffer_tmp_if.data),
            .ready_out(ibuffer_tmp_if.ready)
        );
        assign decode_if.ibuf_pop[w] = ibuffer_tmp_if.valid && ibuffer_tmp_if.ready;
        if (UOP_MAX > 0) begin : g_uop
            VX_uop_sequencer #(
                .INSTANCE_ID (""),
                .WARP_ID  (w)
            ) uop_sequencer (
                .clk       (clk),
                .reset     (reset),
                .input_if  (ibuffer_tmp_if),
                .output_if (ibuffer_if[w])
            );
        end else begin : g_passthru
            assign ibuffer_if[w].valid = ibuffer_tmp_if.valid;
            assign ibuffer_if[w].data  = ibuffer_tmp_if.data;
            assign ibuffer_tmp_if.ready = ibuffer_if[w].ready;
        end
    end
endmodule
