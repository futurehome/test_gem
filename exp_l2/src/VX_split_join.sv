module VX_split_join import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter OUT_REG = 0
) (
    input  wire                     clk,
    input  wire                     reset,
    input  wire                     split_valid,
    input  wire                     sjoin_valid,
    input  wire [NW_WIDTH-1:0]      wid,
    input  split_t                  split,
    input  join_t                   sjoin,
    input  wire [NW_WIDTH-1:0]      stack_wid,
    output wire                     join_valid,
    output wire                     join_is_dvg,
    output wire                     join_is_else,
    output wire [NW_WIDTH-1:0]      join_wid,
    output wire [4-1:0]  join_tmask,
    output wire [PC_BITS-1:0]       join_pc,
    output wire [DV_STACK_SIZEW-1:0] stack_ptr
);
    if (NT_BITS != 0) begin : g_enable
        wire [4-1:0][DV_STACK_SIZEW-1:0] ipdom_wr_ptr;
        wire [4-1:0] orig_tmask;
        wire [PC_BITS-1:0] next_pc;
        wire ipdom_idx;
        wire [(4 + PC_BITS)-1:0] ipdom_val = {split.then_tmask | split.else_tmask, split.next_pc};
        wire sjoin_is_dvg = (sjoin.stack_ptr != ipdom_wr_ptr[wid]);
        VX_ipdom_stack #(
            .WIDTH (4 + PC_BITS),
            .DEPTH (DV_STACK_SIZE)
        ) ipdom_stack (
            .clk   (clk),
            .reset (reset),
            .wid   (wid),
            .d_val (ipdom_val),
            .push  (split_valid && split.is_dvg),
            .pop   (sjoin_valid && sjoin_is_dvg),
            .rd_ptr(sjoin.stack_ptr),
            .q_val ({orig_tmask, next_pc}),
            .q_idx (ipdom_idx),
            .wr_ptr(ipdom_wr_ptr),
            . empty (),
            . full ()
        );
        wire [4-1:0] join_tmask_n = ipdom_idx ? orig_tmask : (~sjoin.tmask & orig_tmask);
        VX_pipe_register #(
            .DATAW  (1 + NW_WIDTH + 1 +  1 + 4 + PC_BITS),
            .RESETW (1),
            .DEPTH  (OUT_REG)
        ) pipe_reg (
            .clk      (clk),
            .reset    (reset),
            .enable   (1'b1),
            .data_in  ({sjoin_valid, wid,      sjoin_is_dvg, ~ipdom_idx,   join_tmask_n, next_pc}),
            .data_out ({join_valid,  join_wid, join_is_dvg,  join_is_else, join_tmask,   join_pc})
        );
        assign stack_ptr = ipdom_wr_ptr[stack_wid];
    end else begin : g_disable
        assign join_valid = sjoin_valid;
        assign join_wid = wid;
        assign join_is_dvg = 0;
        assign join_is_else = 0;
        assign join_tmask = 1'b1;
        assign join_pc = '0;
        assign stack_ptr = '0;
    end
endmodule
