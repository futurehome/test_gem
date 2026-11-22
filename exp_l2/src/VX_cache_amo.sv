module VX_cache_amo import VX_gpu_pkg::*; #(
    parameter IS_LLC          = 0,
    parameter NUM_RES_ENTRIES = 4,
    parameter LINE_ADDR_BITS  = 32,
    parameter WORD_WIDTH      = 32,
    parameter WORD_SIZE       = 4,
    parameter WORD_SEL_WIDTH  = 1,
    parameter TAG_WIDTH       = 1,
    parameter REQ_SEL_WIDTH   = 1,
    parameter ATTR_WIDTH      = 1,
    parameter MSHR_SIZE       = 1,
    parameter MSHR_ADDR_WIDTH = 1,
    parameter WORDS_PER_LINE  = 1,
    parameter WORDS_PER_SECTOR = WORDS_PER_LINE,  
    parameter PIPE_EX         = 0              
) (
    input  wire                          clk,
    input  wire                          reset,
    input  wire                          pipe_stall,
    input  amo_req_t                     amo_st0,
    input  wire                          valid_st0,
    input  wire                          is_creq_st0,
    input  wire                          is_hit_st0,
    input  wire                          is_replay_st0,
    input  amo_req_t                     amo_st1,
    input  wire                          valid_st1,
    input  wire                          is_creq_st1,
    input  wire                          is_hit_st1,
    input  wire                          is_replay_st1,
    input  wire                          do_write_st1,
    input  wire [WORD_WIDTH-1:0]         read_word_st1,
    input  wire [WORD_WIDTH-1:0]         read_word_fwd_st1,  
    input  wire [WORD_SIZE-1:0]          byteen_st1,
    input  wire [WORD_WIDTH-1:0]         write_word_st1,
    input  wire [WORD_SEL_WIDTH-1:0]     word_idx_st0,
    input  wire [WORD_SEL_WIDTH-1:0]     word_idx_st1,
    input  wire [LINE_ADDR_BITS-1:0]     addr_st1,
    input  wire [LINE_ADDR_BITS-1:0]     res_addr_n,    
    input  wire [WORD_SIZE-1:0]          byteen_n,      
    input  wire [WORD_SEL_WIDTH-1:0]     word_idx_n,    
    input  wire [TAG_WIDTH-1:0]          tag_st1,
    input  wire [REQ_SEL_WIDTH-1:0]      req_idx_st1,
    input  wire [ATTR_WIDTH-1:0]         attr_st1,
    input  wire                          wb_fire,
    input  wire                          mshr_allocate_st0,
    input  wire [MSHR_ADDR_WIDTH-1:0]    mshr_alloc_id_st0,
    input  wire [MSHR_ADDR_WIDTH-1:0]    mshr_id_st1,
    input  wire                          mem_rsp_fire,
    input  wire [MSHR_ADDR_WIDTH-1:0]    mem_rsp_id,
    input  wire [WORDS_PER_SECTOR*WORD_WIDTH-1:0] mem_rsp_data,
    input  wire                          is_fill_sel,
    input  wire                          core_req_valid,
    input  wire                          core_req_is_amo,
    input  wire                          core_req_rw,
    input  wire                          core_req_fire,
    input  wire                          rw_st0,
    input  wire                          mshr_probe_pending_ld,
    input  wire                          mshr_probe_pending_amo,
    input  wire                          mshr_any_ld,
    input  wire                          mshr_any_amo,
    input  wire                          mshr_persist_ld,
    input  wire                          mshr_persist_amo,
    output wire                          amo_hit_st1,     
    output wire                          commit_busy,     
    output wire                          chain_stall,     
    output wire                          wb_pending,      
    output wire                          wbq_full,        
    output wire [WORD_WIDTH-1:0]         rsp_data,        
    output wire [WORD_SIZE-1:0]          rd_fwd_mask,
    output wire [WORD_WIDTH-1:0]         rd_fwd_data,
    output wire [LINE_ADDR_BITS-1:0]     wb_addr,
    output wire [WORD_SEL_WIDTH-1:0]     wb_word_idx,
    output wire [WORD_SIZE-1:0]          wb_byteen,
    output wire [WORD_WIDTH-1:0]         wb_data,
    output wire [TAG_WIDTH-1:0]          wb_tag,
    output wire [REQ_SEL_WIDTH-1:0]      wb_idx,
    output wire [ATTR_WIDTH-1:0]         wb_attr,
    output wire                          is_amo_fwd_st0,     
    output wire                          is_amo_fwd_st1,     
    output wire                          is_amo_replay_st1,  
    output wire                          is_passthru_fill_sel,
    output wire [WORD_WIDTH-1:0]         amo_ptw_word_st1,
    output wire                          req_input_defer
);
    reg fresh_r, probe_ld_hit_r, probe_amo_hit_r, persist_ld_r, persist_amo_r;
    always @(posedge clk) begin
        if (reset) begin
            fresh_r         <= 1'b1;
            probe_ld_hit_r  <= 1'b0;
            probe_amo_hit_r <= 1'b0;
            persist_ld_r    <= 1'b0;
            persist_amo_r   <= 1'b0;
        end else begin
            fresh_r         <= ~(core_req_valid && ~core_req_fire);
            probe_ld_hit_r  <= mshr_probe_pending_ld;
            probe_amo_hit_r <= mshr_probe_pending_amo;
            persist_ld_r    <= mshr_persist_ld;
            persist_amo_r   <= mshr_persist_amo;
        end
    end
    wire st0_ld_alloc_any  = mshr_allocate_st0 && ~pipe_stall && ~amo_st0.amo_valid && ~rw_st0;
    wire st0_amo_alloc_any = mshr_allocate_st0 && ~pipe_stall &&  amo_st0.amo_valid;
    reg st1_ld_alloc_r, st1_amo_alloc_r;
    always @(posedge clk) begin
        if (reset) begin
            st1_ld_alloc_r  <= 1'b0;
            st1_amo_alloc_r <= 1'b0;
        end else if (~pipe_stall) begin
            st1_ld_alloc_r  <= mshr_allocate_st0 && ~amo_st0.amo_valid && ~rw_st0;
            st1_amo_alloc_r <= mshr_allocate_st0 &&  amo_st0.amo_valid;
        end
    end
    if (IS_LLC != 0) begin : g_commit
        localparam LANE_SIZE     = (WORD_SIZE < 8) ? WORD_SIZE : 8;
        localparam LANE_WIDTH    = LANE_SIZE * 8;
        localparam NUM_LANES     = WORD_SIZE / LANE_SIZE;
        localparam LANE_IDXW     = ((($clog2(NUM_LANES)) > 0) ? ($clog2(NUM_LANES)) : 1);
        localparam BIT_OFF_BITS  = $clog2(WORD_WIDTH);
        localparam LANE_OFF_BITS = $clog2(LANE_WIDTH);
        localparam AMO_OLD_BITS  = (LANE_WIDTH < 64) ? LANE_WIDTH : 64;
        localparam WBQ_TARGETS = WORDS_PER_LINE * NUM_LANES;
        localparam WBQ_SIZE = (WBQ_TARGETS < 4) ? ((WBQ_TARGETS < 2) ? 2 : WBQ_TARGETS) : 4;
        localparam WBQ_CNTW = $clog2(WBQ_SIZE+1);
        localparam WBQ_IDXW = $clog2(WBQ_SIZE);
        reg [WBQ_CNTW-1:0]           wbq_count;
        reg [LINE_ADDR_BITS-1:0]     wbq_addr   [WBQ_SIZE];
        reg [WORD_SEL_WIDTH-1:0]     wbq_wsel   [WBQ_SIZE];
        reg [LANE_IDXW-1:0]          wbq_lane   [WBQ_SIZE];
        reg [LANE_SIZE-1:0]          wbq_byteen [WBQ_SIZE];
        reg [LANE_WIDTH-1:0]         wbq_data   [WBQ_SIZE];
        reg [TAG_WIDTH-1:0]          wbq_tag    [WBQ_SIZE];
        reg [REQ_SEL_WIDTH-1:0]      wbq_idx    [WBQ_SIZE];
        reg [ATTR_WIDTH-1:0]         wbq_attr   [WBQ_SIZE];
        wire                         wb_pending_r  = (wbq_count != '0);
        wire [LINE_ADDR_BITS-1:0]    wb_addr_r     = wbq_addr[0];
        wire [WORD_SEL_WIDTH-1:0]    wb_word_idx_r = wbq_wsel[0];
        wire [WORD_SIZE-1:0]         wb_byteen_r;
        for (genvar l = 0; l < NUM_LANES; ++l) begin : g_wb_byteen_x
            assign wb_byteen_r[l*LANE_SIZE +: LANE_SIZE] =
                (wbq_lane[0] == LANE_IDXW'(l)) ? wbq_byteen[0] : {LANE_SIZE{1'b0}};
        end
        wire [WORD_WIDTH-1:0]        wb_data_r     = {NUM_LANES{wbq_data[0]}};
        wire [TAG_WIDTH-1:0]         wb_tag_r      = wbq_tag[0];
        wire [REQ_SEL_WIDTH-1:0]     wb_idx_r      = wbq_idx[0];
        wire [ATTR_WIDTH-1:0]        wb_attr_r     = wbq_attr[0];
        reg [1:0]                    post_wb_age;
        reg [LINE_ADDR_BITS-1:0]     post_wb_addr;
        reg [WORD_SEL_WIDTH-1:0]     post_wb_wsel;
        reg [LANE_IDXW-1:0]          post_wb_lane;
        reg [LANE_SIZE-1:0]          post_wb_byteen;
        reg [LANE_WIDTH-1:0]         post_wb_data;
        wire                         post_wb_valid = (post_wb_age != 2'd0);
        reg                          cmp_valid;
        reg [63:0]                   cmp_old, cmp_rhs;
        amo_op_e                     cmp_op;
        reg [1:0]                    cmp_width;
        reg                          cmp_unsigned;
        reg [LANE_OFF_BITS-1:0]      cmp_bit_off;
        reg [LANE_IDXW-1:0]          cmp_lane;
        reg [LINE_ADDR_BITS-1:0]     cmp_addr;
        reg [LANE_SIZE-1:0]          cmp_byteen;
        reg [WORD_SEL_WIDTH-1:0]     cmp_wsel;
        reg [TAG_WIDTH-1:0]          cmp_tag;
        reg [REQ_SEL_WIDTH-1:0]      cmp_idx;
        reg [ATTR_WIDTH-1:0]         cmp_attr;
        wire [((($clog2(WORD_SIZE)) > 0) ? ($clog2(WORD_SIZE)) : 1)-1:0] byte_off_n;
        VX_priority_encoder #(
            .N (WORD_SIZE)
        ) byte_off_enc (
            .data_in    (byteen_n),
            .index_out  (byte_off_n),
            . valid_out (),
            . onehot_out ()
        );
        reg [LANE_IDXW-1:0]     lane_st1;
        reg [LANE_OFF_BITS-1:0] bit_off_st1;
        always @(posedge clk) begin
            if (~pipe_stall) begin
                lane_st1    <= (NUM_LANES > 1) ? LANE_IDXW'(byte_off_n >> $clog2(LANE_SIZE)) : '0;
                bit_off_st1 <= LANE_OFF_BITS'({byte_off_n[((($clog2(LANE_SIZE)) > 0) ? ($clog2(LANE_SIZE)) : 1)-1:0], 3'b0});
            end
        end
        wire [LANE_SIZE-1:0] lane_byteen_st1 = LANE_SIZE'(byteen_st1 >> (lane_st1 * LANE_SIZE));
        wire                wb_push;
        wire                wb_coalesce;
        wire [WBQ_IDXW-1:0] wb_slot;
        wire wb_enq = wb_push && ~wb_coalesce;
        wire [WBQ_CNTW-1:0] wbq_count_n = (wb_enq && ~wb_fire) ? (wbq_count + WBQ_CNTW'(1))
                                        : (~wb_enq && wb_fire) ? (wbq_count - WBQ_CNTW'(1))
                                                               : wbq_count;
        wire [WBQ_SIZE-1:0] wbq_key_st1;
        for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_wbq_key_st1
            assign wbq_key_st1[i] = (wbq_addr[i] == addr_st1) && (wbq_wsel[i] == word_idx_st1);
        end
        wire post_key_st1 = (post_wb_addr == addr_st1) && (post_wb_wsel == word_idx_st1);
        wire [WBQ_SIZE-1:0][NUM_LANES-1:0] wbq_lane_hit;
        wire [NUM_LANES-1:0]               post_lane_hit;
        if ((PIPE_EX != 0) && (NUM_LANES > 1)) begin : g_hit_reg
            wire [WBQ_SIZE-1:0] wbq_key_n;
            for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_wbq_key_n
                assign wbq_key_n[i] = (wbq_addr[i] == res_addr_n) && (wbq_wsel[i] == word_idx_n);
            end
            wire cmp_key_st1 = (cmp_addr == addr_st1) && (cmp_wsel == word_idx_st1);
            wire cmp_key_n   = (cmp_addr == res_addr_n) && (cmp_wsel == word_idx_n);
            wire post_key_n  = (post_wb_addr == res_addr_n) && (post_wb_wsel == word_idx_n);
            wire [WBQ_SIZE-1:0] wbq_key  = pipe_stall ? wbq_key_st1 : wbq_key_n;
            wire                cmp_key  = pipe_stall ? cmp_key_st1 : cmp_key_n;
            wire                post_key = pipe_stall ? post_key_st1 : post_key_n;
            wire post_wb_valid_n = wb_fire || (post_wb_age == 2'd2);
            reg [WBQ_SIZE-1:0]      hit_n;
            reg [LANE_IDXW-1:0]     lane_n [WBQ_SIZE];
            always @(*) begin
                for (integer i = 0; i < WBQ_SIZE; ++i) begin
                    if (wb_push && (wb_slot == WBQ_IDXW'(i))) begin
                        hit_n[i]  = cmp_key;
                        lane_n[i] = cmp_lane;
                    end else if (wb_fire && (i < WBQ_SIZE-1)) begin
                        hit_n[i]  = (WBQ_CNTW'(i) < wbq_count_n) && wbq_key[(i < WBQ_SIZE-1) ? (i + 1) : i];
                        lane_n[i] = wbq_lane[(i < WBQ_SIZE-1) ? (i + 1) : i];
                    end else begin
                        hit_n[i]  = (WBQ_CNTW'(i) < wbq_count_n) && wbq_key[i];
                        lane_n[i] = wbq_lane[i];
                    end
                end
            end
            wire                 post_hit_n  = post_wb_valid_n && (wb_fire ? wbq_key[0] : post_key);
            wire [LANE_IDXW-1:0] post_lane_n = wb_fire ? wbq_lane[0] : post_wb_lane;
            reg [WBQ_SIZE-1:0][NUM_LANES-1:0] wbq_lane_hit_r;
            reg [NUM_LANES-1:0]               post_lane_hit_r;
            always @(posedge clk) begin
                if (reset) begin
                    wbq_lane_hit_r  <= '0;
                    post_lane_hit_r <= '0;
                end else begin
                    for (integer i = 0; i < WBQ_SIZE; ++i) begin
                        for (integer l = 0; l < NUM_LANES; ++l) begin
                            wbq_lane_hit_r[i][l] <= hit_n[i] && (lane_n[i] == LANE_IDXW'(l));
                        end
                    end
                    for (integer l = 0; l < NUM_LANES; ++l) begin
                        post_lane_hit_r[l] <= post_hit_n && (post_lane_n == LANE_IDXW'(l));
                    end
                end
            end
            assign wbq_lane_hit  = wbq_lane_hit_r;
            assign post_lane_hit = post_lane_hit_r;
        end else begin : g_hit_live
            for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_wbq
                for (genvar l = 0; l < NUM_LANES; ++l) begin : g_lane
                    assign wbq_lane_hit[i][l] = (WBQ_CNTW'(i) < wbq_count) && wbq_key_st1[i]
                                             && (wbq_lane[i] == LANE_IDXW'(l));
                end
            end
            for (genvar l = 0; l < NUM_LANES; ++l) begin : g_post_lane
                assign post_lane_hit[l] = post_wb_valid && post_key_st1 && (post_wb_lane == LANE_IDXW'(l));
            end
        end
        wire [WBQ_SIZE-1:0] wbq_word_hit;
        for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_word_hit
            assign wbq_word_hit[i] = (| wbq_lane_hit[i]);
        end
        for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_key_check
            for (genvar l = 0; l < NUM_LANES; ++l) begin : g_lane
            end
        end
        for (genvar l = 0; l < NUM_LANES; ++l) begin : g_post_check
        end
        reg [WORD_SIZE-1:0]  rd_fwd_mask_w;
        reg [WORD_WIDTH-1:0] rd_fwd_data_w;
        always @(*) begin
            rd_fwd_mask_w = '0;
            rd_fwd_data_w = '0;
            for (integer i = 0; i < WBQ_SIZE; ++i) begin
                for (integer b = 0; b < WORD_SIZE; ++b) begin
                    if (wbq_lane_hit[i][b / LANE_SIZE] && wbq_byteen[i][b % LANE_SIZE]) begin
                        rd_fwd_mask_w[b]        = 1'b1;
                        rd_fwd_data_w[b*8 +: 8] = rd_fwd_data_w[b*8 +: 8]
                                                | wbq_data[i][(b % LANE_SIZE)*8 +: 8];
                    end
                end
            end
            for (integer b = 0; b < WORD_SIZE; ++b) begin
                if (post_lane_hit[b / LANE_SIZE] && post_wb_byteen[b % LANE_SIZE]) begin
                    rd_fwd_mask_w[b]        = 1'b1;
                    rd_fwd_data_w[b*8 +: 8] = rd_fwd_data_w[b*8 +: 8]
                                            | post_wb_data[(b % LANE_SIZE)*8 +: 8];
                end
            end
        end
        for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_post_disjoint
        end
        assign rd_fwd_mask = rd_fwd_mask_w;
        assign rd_fwd_data = rd_fwd_data_w;
        wire [LANE_WIDTH-1:0] read_lane_st1     = LANE_WIDTH'(read_word_st1 >> (lane_st1 * LANE_WIDTH));
        wire [LANE_SIZE-1:0]  lane_fwd_mask_st1 = LANE_SIZE'(rd_fwd_mask_w >> (lane_st1 * LANE_SIZE));
        wire [LANE_WIDTH-1:0] lane_fwd_data_st1 = LANE_WIDTH'(rd_fwd_data_w >> (lane_st1 * LANE_WIDTH));
        wire [LANE_WIDTH-1:0] line_lane_st1;
        for (genvar b = 0; b < LANE_SIZE; ++b) begin : g_line_lane_fwd
            assign line_lane_st1[b*8 +: 8] = lane_fwd_mask_st1[b] ? lane_fwd_data_st1[b*8 +: 8]
                                                                  : read_lane_st1[b*8 +: 8];
        end
        wire wb_self_stc;
        VX_pipe_register #(
            .DATAW  (1),
            .RESETW (1),
            .DEPTH  (2 + PIPE_EX)
        ) reg_wb_self (
            .clk      (clk),
            .reset    (reset),
            .enable   (~pipe_stall),
            .data_in  (wb_fire),
            .data_out (wb_self_stc)
        );
        wire store_supersede = do_write_st1 && ~wb_self_stc && ~pipe_stall;
        reg [WBQ_SIZE-1:0] wbq_clr_hit;
        always @(*) begin
            for (integer i = 0; i < WBQ_SIZE; ++i) begin
                wbq_clr_hit[i] = store_supersede && wbq_word_hit[i];
            end
        end
        wire post_wb_clr = store_supersede && (| post_lane_hit);
        wire [LANE_SIZE-1:0] clr_byteen [WBQ_SIZE];
        for (genvar i = 0; i < WBQ_SIZE; ++i) begin : g_clr_byteen
            assign clr_byteen[i] = LANE_SIZE'(byteen_st1 >> (wbq_lane[i] * LANE_SIZE));
        end
        wire [LANE_SIZE-1:0] post_wb_clr_byteen = LANE_SIZE'(byteen_st1 >> (post_wb_lane * LANE_SIZE));
        wire [LANE_WIDTH-1:0] line_lane_shifted_st1 = line_lane_st1 >> bit_off_st1;
        wire [LANE_WIDTH-1:0] rhs_lane_st1 = LANE_WIDTH'(write_word_st1 >> (lane_st1 * LANE_WIDTH));
        wire [LANE_WIDTH-1:0] rhs_lane_shifted_st1  = rhs_lane_st1 >> bit_off_st1;
        wire [1:0] width_st1 = ($countones(lane_byteen_st1) == 8) ? 2'd3 : 2'd2;
        wire [63:0] rhs_st1 = (width_st1 == 2'd2)
                            ? 64'({32'h0, rhs_lane_shifted_st1[31:0]})
                            : 64'(rhs_lane_shifted_st1[AMO_OLD_BITS-1:0]);
        wire [63:0] old_st1 = (width_st1 == 2'd2)
                            ? 64'({32'h0, line_lane_shifted_st1[31:0]})
                            : 64'(line_lane_shifted_st1[AMO_OLD_BITS-1:0]);
        wire        res_check;
        wire amo_hit_w = amo_st1.amo_valid && is_hit_st1 && valid_st1 && is_creq_st1;
        wire sc_fail_st1 = (amo_st1.amo_op == AMO_OP_SC) && ~res_check;
        wire do_store_st1 = amo_hit_w && (amo_st1.amo_op != AMO_OP_LR) && ~sc_fail_st1;
        wire do_store_st0 = amo_st0.amo_valid && valid_st0 && is_creq_st0 && is_hit_st0
                         && (amo_st0.amo_op != AMO_OP_LR);
        wire res_reserve    = amo_hit_w && (amo_st1.amo_op == AMO_OP_LR);
        wire res_clear      = amo_hit_w && (amo_st1.amo_op == AMO_OP_SC);
        wire res_invalidate = do_store_st1 || do_write_st1;
        wire [63:0] new_word;
        wire [63:0] ret_word_unused;
        VX_amo_unit #(
            .NUM_RES_ENTRIES (NUM_RES_ENTRIES),
            .LINE_ADDR_BITS  (LINE_ADDR_BITS),
            .DATA_WIDTH      (AMO_OLD_BITS),   
            .ARITH_WIDTH     ((((32) < (AMO_OLD_BITS)) ? (32) : (AMO_OLD_BITS)))  
        ) amo_unit (
            .clk           (clk),
            .reset         (reset),
            .pipe_stall    (pipe_stall),
            .compute_op    (cmp_op),
            .compute_unsigned (cmp_unsigned),
            .compute_width (cmp_width),
            .compute_old   (cmp_old),
            .compute_rhs   (cmp_rhs),
            .compute_cmp   (64'b0),
            .compute_new_word (new_word),
            .compute_ret_word (ret_word_unused),
            .res_reserve   (res_reserve),
            .res_clear     (res_clear),
            .res_invalidate(res_invalidate),
            .res_hart_id   (amo_st1.hart_id),
            .res_line_addr (addr_st1),
            .res_line_addr_n (res_addr_n),   
            .res_check     (res_check)
        );
        wire [LANE_WIDTH-1:0] wb_data_w = LANE_WIDTH'(new_word) << cmp_bit_off;
        assign wb_push = cmp_valid && ~(do_store_st1 && ~pipe_stall);
        reg [WBQ_SIZE-1:0]  wb_coal_hit;
        reg [WBQ_IDXW-1:0]  wb_coal_idx;     
        always @(*) begin
            wb_coal_idx = '0;
            for (integer i = 0; i < WBQ_SIZE; ++i) begin
                wb_coal_hit[i] = (WBQ_CNTW'(i) < wbq_count) && (wbq_addr[i] == cmp_addr)
                              && (wbq_wsel[i] == cmp_wsel) && (wbq_lane[i] == cmp_lane);
                if (wb_coal_hit[i]) begin
                    wb_coal_idx = WBQ_IDXW'(i);
                end
            end
        end
        wire wb_coalesce_hold  = (| wb_coal_hit);
        wire wb_coalesce_drain = (| wb_coal_hit[WBQ_SIZE-1:1]);
        assign wb_coalesce = wb_fire ? wb_coalesce_drain : wb_coalesce_hold;
        wire [LANE_WIDTH-1:0] coal_src_data   = wbq_data[wb_coal_idx];
        wire [LANE_SIZE-1:0]  coal_src_byteen = wbq_byteen[wb_coal_idx];
        wire [WBQ_IDXW-1:0] wb_slot_hold  = wb_coalesce_hold ? wb_coal_idx : WBQ_IDXW'(wbq_count);
        wire [WBQ_IDXW-1:0] wb_slot_drain = wb_coalesce_drain ? (wb_coal_idx - WBQ_IDXW'(1))
                                                              : WBQ_IDXW'(wbq_count - WBQ_CNTW'(1));
        assign wb_slot = wb_fire ? wb_slot_drain : wb_slot_hold;
        wire post_push_post = wb_push && (post_wb_addr == cmp_addr) && (post_wb_wsel == cmp_wsel)
                           && (post_wb_lane == cmp_lane);
        wire post_push_head = wb_push && (wbq_addr[0] == cmp_addr) && (wbq_wsel[0] == cmp_wsel)
                           && (wbq_lane[0] == cmp_lane);
        always @(posedge clk) begin
            if (reset) begin
                cmp_valid   <= 1'b0;
                wbq_count   <= '0;
                post_wb_age <= 2'd0;
            end else begin
                if (wb_fire) begin
                    post_wb_age    <= 2'd2;
                    post_wb_addr   <= wbq_addr[0];
                    post_wb_wsel   <= wbq_wsel[0];
                    post_wb_lane   <= wbq_lane[0];
                    post_wb_byteen <= wbq_byteen[0] & ~(wbq_clr_hit[0] ? clr_byteen[0] : {LANE_SIZE{1'b0}})
                                                    & ~(post_push_head ? cmp_byteen : {LANE_SIZE{1'b0}});
                    post_wb_data   <= wbq_data[0];
                end else begin
                    if (post_wb_valid) begin
                        post_wb_age <= post_wb_age - 2'd1;
                    end
                    post_wb_byteen <= post_wb_byteen & ~(post_wb_clr ? post_wb_clr_byteen : {LANE_SIZE{1'b0}})
                                                     & ~(post_push_post ? cmp_byteen : {LANE_SIZE{1'b0}});
                end
                if (do_store_st1 && ~pipe_stall) begin
                    cmp_valid    <= 1'b1;
                    cmp_old      <= old_st1;
                    cmp_rhs      <= rhs_st1;
                    cmp_op       <= amo_st1.amo_op;
                    cmp_width    <= width_st1;
                    cmp_unsigned <= amo_st1.amo_unsigned;
                    cmp_bit_off  <= bit_off_st1;
                    cmp_lane     <= lane_st1;
                    cmp_addr     <= addr_st1;
                    cmp_byteen   <= lane_byteen_st1;
                    cmp_wsel     <= word_idx_st1;
                    cmp_tag      <= tag_st1;
                    cmp_idx      <= req_idx_st1;
                    cmp_attr     <= attr_st1;
                end else if (cmp_valid) begin
                    cmp_valid <= 1'b0;
                end
                if (wb_fire) begin
                    for (integer i = 0; i < WBQ_SIZE-1; ++i) begin
                        wbq_addr[i]   <= wbq_addr[i+1];
                        wbq_wsel[i]   <= wbq_wsel[i+1];
                        wbq_lane[i]   <= wbq_lane[i+1];
                        wbq_byteen[i] <= wbq_byteen[i+1] & ~(wbq_clr_hit[i+1] ? clr_byteen[i+1] : {LANE_SIZE{1'b0}});
                        wbq_data[i]   <= wbq_data[i+1];
                        wbq_tag[i]    <= wbq_tag[i+1];
                        wbq_idx[i]    <= wbq_idx[i+1];
                        wbq_attr[i]   <= wbq_attr[i+1];
                    end
                end else begin
                    for (integer i = 0; i < WBQ_SIZE; ++i) begin
                        if (wbq_clr_hit[i]) begin
                            wbq_byteen[i] <= wbq_byteen[i] & ~clr_byteen[i];
                        end
                    end
                end
                if (wb_push) begin
                    wbq_addr[wb_slot] <= cmp_addr;
                    wbq_wsel[wb_slot] <= cmp_wsel;
                    wbq_lane[wb_slot] <= cmp_lane;
                    wbq_tag[wb_slot]  <= cmp_tag;
                    wbq_idx[wb_slot]  <= cmp_idx;
                    wbq_attr[wb_slot] <= cmp_attr;
                    wbq_byteen[wb_slot] <= cmp_byteen | (wb_coalesce ? coal_src_byteen : {LANE_SIZE{1'b0}});
                    for (integer b = 0; b < LANE_SIZE; ++b) begin
                        if (cmp_byteen[b])
                            wbq_data[wb_slot][b*8 +: 8] <= wb_data_w[b*8 +: 8];
                        else if (wb_coalesce)
                            wbq_data[wb_slot][b*8 +: 8] <= coal_src_data[b*8 +: 8];
                    end
                end
                wbq_count <= wbq_count_n;
            end
        end
        wire [WORD_WIDTH-1:0] rsp_byte_mask;
        for (genvar b = 0; b < WORD_SIZE; ++b) begin : g_rsp_mask
            assign rsp_byte_mask[b*8 +: 8] = {8{byteen_st1[b]}};
        end
        wire [BIT_OFF_BITS-1:0] full_bit_off_st1 = (NUM_LANES > 1)
                                                 ? BIT_OFF_BITS'({lane_st1, bit_off_st1})
                                                 : BIT_OFF_BITS'(bit_off_st1);
        wire [WORD_WIDTH-1:0] amo_old_inplace = read_word_fwd_st1 & rsp_byte_mask;
        wire [WORD_WIDTH-1:0] sc_rsp_inplace  = WORD_WIDTH'(sc_fail_st1) << full_bit_off_st1;
        assign amo_hit_st1 = amo_hit_w;
        assign rsp_data    = (amo_st1.amo_op == AMO_OP_SC) ? sc_rsp_inplace : amo_old_inplace;
        wire amo_inflight;
        if (PIPE_EX == 0) begin : g_no_bridge
            assign amo_inflight = 1'b0;
        end else begin : g_bridge
            reg [PIPE_EX-1:0] store_inflight;
            always @(posedge clk) begin
                if (reset) begin
                    store_inflight <= '0;
                end else if (~pipe_stall) begin
                    store_inflight[0] <= do_store_st0;
                    for (int i = 1; i < PIPE_EX; ++i) begin
                        store_inflight[i] <= store_inflight[i-1];
                    end
                end
            end
            assign amo_inflight = (| store_inflight);
        end
        assign commit_busy = do_store_st0 || amo_inflight || do_store_st1 || cmp_valid || wb_pending_r;
        reg chain_match_r;
        wire [LINE_ADDR_BITS-1:0] cmp_addr_n = do_store_st1 ? addr_st1 : cmp_addr;
        always @(posedge clk) begin
            if (reset) begin
                chain_match_r <= 1'b0;
            end else if (~pipe_stall) begin
                chain_match_r <= (cmp_addr_n == res_addr_n);
            end
        end
        assign chain_stall = cmp_valid && valid_st1 && is_creq_st1 && (chain_match_r || amo_st1.amo_valid);
        localparam AMO_CNTW = $clog2(PIPE_EX + 2);
        wire st0_amo = amo_st0.amo_valid && valid_st0 && is_creq_st0;
        wire st1_amo = amo_st1.amo_valid && valid_st1 && is_creq_st1;
        wire amo_cnt_inc = st0_amo && ~pipe_stall;
        wire amo_cnt_dec = st1_amo && ~pipe_stall;
        reg [AMO_CNTW-1:0] amo_pipe_cnt;
        reg wbq_full_r;
        always @(posedge clk) begin
            if (reset) begin
                amo_pipe_cnt <= '0;
                wbq_full_r   <= 1'b0;
            end else begin
                if (amo_cnt_inc != amo_cnt_dec) begin
                    amo_pipe_cnt <= amo_cnt_inc ? (amo_pipe_cnt + AMO_CNTW'(1))
                                                : (amo_pipe_cnt - AMO_CNTW'(1));
                end
                wbq_full_r <= (32'(wbq_count) + 32'(amo_pipe_cnt) + 32'(cmp_valid) + 32'(st0_amo) + 1) >= WBQ_SIZE;
            end
        end
        assign wbq_full = wbq_full_r;
        if ((((32) < (AMO_OLD_BITS)) ? (32) : (AMO_OLD_BITS)) < AMO_OLD_BITS) begin : g_arith_width_guard
        end
        assign wb_pending  = wb_pending_r;
        assign wb_addr     = wb_addr_r;
        assign wb_word_idx = wb_word_idx_r;
        assign wb_byteen   = wb_byteen_r;
        assign wb_data     = wb_data_r;
        assign wb_tag      = wb_tag_r;
        assign wb_idx      = wb_idx_r;
        assign wb_attr     = wb_attr_r;
        assign is_amo_fwd_st0       = 1'b0;
        assign is_amo_fwd_st1       = 1'b0;
        assign is_amo_replay_st1    = 1'b0;
        assign is_passthru_fill_sel = 1'b0;
        assign amo_ptw_word_st1     = '0;
        assign req_input_defer = core_req_valid
                              && (st0_amo_alloc_any || st1_amo_alloc_r || persist_amo_r
                               || (fresh_r ? mshr_any_amo : probe_amo_hit_r));
    end else begin : g_passthru
        assign is_amo_fwd_st0    = amo_st0.amo_valid && valid_st0 && is_creq_st0 && ~is_replay_st0;
        assign is_amo_fwd_st1    = amo_st1.amo_valid && valid_st1 && is_creq_st1 && ~is_replay_st1;
        assign is_amo_replay_st1 = amo_st1.amo_valid && valid_st1 && is_creq_st1 && is_replay_st1;
        reg [MSHR_SIZE-1:0]      ptw_flag;    
        reg [WORD_SEL_WIDTH-1:0] ptw_wsel [MSHR_SIZE];
        reg [WORD_WIDTH-1:0]     ptw_word [MSHR_SIZE];
        wire [WORDS_PER_SECTOR-1:0][WORD_WIDTH-1:0] mem_rsp_words = mem_rsp_data;
        assign is_passthru_fill_sel = is_fill_sel && ptw_flag[mem_rsp_id];
        assign amo_ptw_word_st1     = ptw_word[mshr_id_st1];
        always @(posedge clk) begin
            if (reset) begin
                ptw_flag <= '0;
            end else begin
                if (is_amo_fwd_st0 && mshr_allocate_st0 && ~pipe_stall) begin
                    ptw_flag[mshr_alloc_id_st0] <= 1'b1;
                    ptw_wsel[mshr_alloc_id_st0] <= word_idx_st0;
                end
                if (mem_rsp_fire && ptw_flag[mem_rsp_id]) begin
                    ptw_word[mem_rsp_id] <= mem_rsp_words[ptw_wsel[mem_rsp_id]];
                    ptw_flag[mem_rsp_id] <= 1'b0;
                end
            end
        end
        wire amo_input_defer  = core_req_valid && core_req_is_amo
                             && (st0_ld_alloc_any || st1_ld_alloc_r || persist_ld_r
                              || (fresh_r ? mshr_any_ld : probe_ld_hit_r));
        wire load_input_defer = core_req_valid && ~core_req_is_amo && ~core_req_rw
                             && (st0_amo_alloc_any || st1_amo_alloc_r || persist_amo_r
                              || (fresh_r ? mshr_any_amo : probe_amo_hit_r));
        assign req_input_defer = amo_input_defer || load_input_defer;
        assign amo_hit_st1 = 1'b0;
        assign commit_busy = 1'b0;
        assign chain_stall = 1'b0;
        assign wb_pending  = 1'b0;
        assign wbq_full    = 1'b0;
        assign rsp_data    = '0;
        assign rd_fwd_mask = '0;
        assign rd_fwd_data = '0;
        assign wb_addr     = '0;
        assign wb_word_idx = '0;
        assign wb_byteen   = '0;
        assign wb_data     = '0;
        assign wb_tag      = '0;
        assign wb_idx      = '0;
        assign wb_attr     = '0;
    end
endmodule
