module VX_lsu_agu import VX_gpu_pkg::*; (
    input  wire [32-1:0] base,     
    input  wire [32-1:0] stride,   
    input  wire [11:0]             offset,   
    input  wire [1:0]              pack,     
    output wire [32-1:0] addr
);
    wire is_pack = (pack != 2'b00);
    wire [1:0] uop_idx = offset[1:0];
    wire [32-1:0] addend_b = is_pack ? ({32{uop_idx[0]}} & stride)
                                               : {{(32-$bits(offset)+1){offset[$bits(offset)-1]}}, offset[$bits(offset)-2:0]};
    wire [32-1:0] addend_c = is_pack ? ({32{uop_idx[1]}} & (stride << 1))
                                               : '0;
    wire [32+1:0] csa_sum, csa_carry;
    VX_csa_32 #(
        .N (32)
    ) agu_csa (
        .a     (base),
        .b     (addend_b),
        .c     (addend_c),
        .sum   (csa_sum),
        .carry (csa_carry)
    );
    wire [32-1:0] lin_addr = csa_sum[32-1:0] + csa_carry[32-1:0];
    if (4 > 1) begin : g_stack_interleave
        localparam WORD_BITS   = $clog2(32 / 8);
        localparam THREAD_BITS = $clog2(4);
        localparam STACK_BITS  = 13;
        localparam SLOT_BITS   = STACK_BITS - WORD_BITS;
        localparam GROUP_BITS  = STACK_BITS + THREAD_BITS;
        localparam HI_BITS     = 32 - GROUP_BITS;
        localparam [32-1:0] BOT_LSB = STACK_WINDOW_BOTTOM & -STACK_WINDOW_BOTTOM;
        localparam ALIGN_BITS  = (BOT_LSB == '0) ? 32 : $clog2(BOT_LSB);
        localparam CORR_BITS   = (GROUP_BITS > ALIGN_BITS) ? (GROUP_BITS - ALIGN_BITS) : 0;
        localparam WIN_BITS    = 32 - STACK_BITS;
        localparam [GROUP_BITS-1:0] BOT_LO = STACK_WINDOW_BOTTOM[GROUP_BITS-1:0];
        localparam [HI_BITS-1:0]    BOT_HI = STACK_WINDOW_BOTTOM[32-1:GROUP_BITS];
        wire [WIN_BITS-1:0] lin_win = lin_addr[32-1:STACK_BITS];
        wire in_stack = (lin_win >= WIN_BITS'(STACK_WINDOW_BOTTOM >> STACK_BITS))
                     && (lin_win <  WIN_BITS'(STACK_WINDOW_TOP >> STACK_BITS));
        wire [GROUP_BITS-1:0] lin_lo = lin_addr[GROUP_BITS-1:0];
        wire [HI_BITS-1:0]    lin_hi = lin_addr[32-1:GROUP_BITS];
        wire [GROUP_BITS-1:0] off_lo;
        wire                  off_borrow;
        if (CORR_BITS == 0) begin : g_off_aligned
            assign off_lo     = lin_lo;
            assign off_borrow = 1'b0;
        end else begin : g_off_corr
            wire [CORR_BITS:0] diff = {1'b0, lin_lo[GROUP_BITS-1:ALIGN_BITS]}
                                    - {1'b0, BOT_LO[GROUP_BITS-1:ALIGN_BITS]};
            assign off_lo     = {diff[CORR_BITS-1:0], lin_lo[ALIGN_BITS-1:0]};
            assign off_borrow = diff[CORR_BITS];
        end
        wire [SLOT_BITS-1:0] stack_group;
        if (SLOT_BITS <= HI_BITS) begin : g_group_narrow
            assign stack_group = lin_hi[SLOT_BITS-1:0] - BOT_HI[SLOT_BITS-1:0]
                               - SLOT_BITS'(off_borrow);
        end else begin : g_group_wide
            assign stack_group = SLOT_BITS'(lin_hi - BOT_HI - HI_BITS'(off_borrow));
        end
        wire [SLOT_BITS-1:0] stack_slot = off_lo[STACK_BITS-1:WORD_BITS] ^ stack_group;
        wire [GROUP_BITS-1:0] swz_lo = {
            stack_slot,
            off_lo[GROUP_BITS-1:STACK_BITS],
            off_lo[WORD_BITS-1:0]
        };
        wire [GROUP_BITS-1:0] addr_lo;
        wire                  addr_carry;
        if (CORR_BITS == 0) begin : g_out_aligned
            assign addr_lo    = swz_lo;
            assign addr_carry = 1'b0;
        end else begin : g_out_corr
            wire [CORR_BITS:0] sum = {1'b0, swz_lo[GROUP_BITS-1:ALIGN_BITS]}
                                   + {1'b0, BOT_LO[GROUP_BITS-1:ALIGN_BITS]};
            assign addr_lo    = {sum[CORR_BITS-1:0], swz_lo[ALIGN_BITS-1:0]};
            assign addr_carry = sum[CORR_BITS];
        end
        wire [HI_BITS-1:0] addr_hi = lin_hi - HI_BITS'(off_borrow) + HI_BITS'(addr_carry);
        assign addr = in_stack ? {addr_hi, addr_lo} : lin_addr;
    end else begin : g_stack_linear
        assign addr = lin_addr;
    end
endmodule
