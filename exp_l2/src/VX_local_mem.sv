module VX_local_mem import VX_gpu_pkg::*; #(
    parameter string  INSTANCE_ID = "",
    parameter SIZE              = (1024*16*8),
    parameter NUM_REQS          = 4,
    parameter NUM_BANKS         = 4,
    parameter ADDR_WIDTH        = $clog2(SIZE),
    parameter WORD_SIZE         = 32/8,
    parameter TAG_WIDTH         = 16,
    parameter DMA_ENABLE        = 0,
    parameter DMA_TAG_WIDTH     = 1,
    parameter AMO_ENABLE        = 0,
    parameter OUT_BUF           = 0
 ) (
    input wire clk,
    input wire reset,
    VX_mem_bus_if lsu_bus_if [NUM_REQS],
    VX_mem_bus_if dma_bus_if
);
    localparam REQ_SEL_BITS    = $clog2(NUM_REQS);
    localparam REQ_SEL_WIDTH   = (((REQ_SEL_BITS) > 0) ? (REQ_SEL_BITS) : 1);
    localparam WORD_WIDTH      = WORD_SIZE * 8;
    localparam NUM_WORDS       = SIZE / WORD_SIZE;
    localparam WORDS_PER_BANK  = NUM_WORDS / NUM_BANKS;
    localparam BANK_ADDR_WIDTH = $clog2(WORDS_PER_BANK);
    localparam BANK_SEL_BITS   = $clog2(NUM_BANKS);
    localparam BANK_SEL_WIDTH  = (((BANK_SEL_BITS) > 0) ? (BANK_SEL_BITS) : 1);
    localparam AMO_CMP_WIDTH   = 0;
    localparam AMO_SB_WIDTH    = 1 + $bits(amo_op_e) + 1 + HART_ID_WIDTH + AMO_CMP_WIDTH;
    localparam REQ_DATAW       = 1 + BANK_ADDR_WIDTH + WORD_SIZE + WORD_WIDTH + TAG_WIDTH + AMO_SB_WIDTH;
    localparam RSP_DATAW       = WORD_WIDTH + TAG_WIDTH;
    wire [NUM_REQS-1:0][BANK_SEL_WIDTH-1:0] req_bank_idx;
    if (NUM_BANKS > 1) begin : g_req_bank_idx
        for (genvar i = 0; i < NUM_REQS; ++i) begin : g_req_bank_idxs
            assign req_bank_idx[i] = lsu_bus_if[i].req_data.addr[0 +: BANK_SEL_BITS];
        end
    end else begin : g_req_bank_idx_0
        assign req_bank_idx = 0;
    end
    wire [NUM_REQS-1:0][BANK_ADDR_WIDTH-1:0] req_bank_addr;
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_req_bank_addr
        assign req_bank_addr[i] = lsu_bus_if[i].req_data.addr[BANK_SEL_BITS +: BANK_ADDR_WIDTH];
    end
    wire [NUM_REQS-1:0]                  req_amo_valid;
    wire [NUM_REQS-1:0][$bits(amo_op_e)-1:0] req_amo_op;
    wire [NUM_REQS-1:0]                  req_amo_unsigned;
    wire [NUM_REQS-1:0][HART_ID_WIDTH-1:0] req_amo_hart_id;
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_req_amo
        mem_bus_attr_t lane_attr;
        assign lane_attr = mem_bus_attr_t'(lsu_bus_if[i].req_data.attr);
        assign req_amo_valid[i]    = AMO_ENABLE ? lane_attr.amo.amo_valid : 1'b0;
        assign req_amo_op[i]       = AMO_ENABLE ? lane_attr.amo.amo_op : '0;
        assign req_amo_unsigned[i] = AMO_ENABLE ? lane_attr.amo.amo_unsigned : 1'b0;
        assign req_amo_hart_id[i]  = AMO_ENABLE ? lane_attr.amo.hart_id : '0;
    end
    wire [NUM_BANKS-1:0]                    per_bank_req_valid;
    wire [NUM_BANKS-1:0]                    per_bank_req_rw;
    wire [NUM_BANKS-1:0][BANK_ADDR_WIDTH-1:0] per_bank_req_addr;
    wire [NUM_BANKS-1:0][WORD_SIZE-1:0]     per_bank_req_byteen;
    wire [NUM_BANKS-1:0][WORD_WIDTH-1:0]    per_bank_req_data;
    wire [NUM_BANKS-1:0][TAG_WIDTH-1:0]     per_bank_req_tag;
    wire [NUM_BANKS-1:0]                    per_bank_req_amo_valid;
    wire [NUM_BANKS-1:0][$bits(amo_op_e)-1:0] per_bank_req_amo_op;
    wire [NUM_BANKS-1:0]                    per_bank_req_amo_unsigned;
    wire [NUM_BANKS-1:0][HART_ID_WIDTH-1:0] per_bank_req_amo_hart_id;
    wire [NUM_BANKS-1:0][REQ_SEL_WIDTH-1:0] per_bank_req_idx;
    wire [NUM_BANKS-1:0]                    per_bank_req_ready;
    wire [NUM_BANKS-1:0][REQ_DATAW-1:0]     per_bank_req_data_aos;
    wire [NUM_REQS-1:0]                 req_valid_in;
    wire [NUM_REQS-1:0][REQ_DATAW-1:0]  req_data_in;
    wire [NUM_REQS-1:0]                 req_ready_in;
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_req_data_in
        assign req_valid_in[i] = lsu_bus_if[i].req_valid;
        assign req_data_in[i] = {
            req_amo_valid[i],
            req_amo_op[i],
            req_amo_unsigned[i],
            req_amo_hart_id[i],
            lsu_bus_if[i].req_data.rw,
            req_bank_addr[i],
            lsu_bus_if[i].req_data.data,
            lsu_bus_if[i].req_data.byteen,
            lsu_bus_if[i].req_data.tag
        };
        assign lsu_bus_if[i].req_ready = req_ready_in[i];
    end
    VX_stream_xbar #(
        .NUM_INPUTS  (NUM_REQS),
        .NUM_OUTPUTS (NUM_BANKS),
        .DATAW       (REQ_DATAW),
        .PERF_CTR_BITS (PERF_CTR_BITS),
        .ARBITER     ("P"),
        .OUT_BUF     (3)  
    ) req_xbar (
        .clk       (clk),
        .reset     (reset),
        . collisions (),
        .valid_in  (req_valid_in),
        .data_in   (req_data_in),
        .sel_in    (req_bank_idx),
        .ready_in  (req_ready_in),
        .valid_out (per_bank_req_valid),
        .data_out  (per_bank_req_data_aos),
        .sel_out   (per_bank_req_idx),
        .ready_out (per_bank_req_ready)
    );
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_req_data_soa
        assign {
            per_bank_req_amo_valid[i],
            per_bank_req_amo_op[i],
            per_bank_req_amo_unsigned[i],
            per_bank_req_amo_hart_id[i],
            per_bank_req_rw[i],
            per_bank_req_addr[i],
            per_bank_req_data[i],
            per_bank_req_byteen[i],
            per_bank_req_tag[i]
        } = per_bank_req_data_aos[i];
    end
    wire [NUM_BANKS-1:0]                 per_bank_rsp_valid;
    wire [NUM_BANKS-1:0][WORD_WIDTH-1:0] per_bank_rsp_data;
    wire [NUM_BANKS-1:0][WORD_WIDTH-1:0] bank_lsu_rsp_data;
    wire [NUM_BANKS-1:0][REQ_SEL_WIDTH-1:0] per_bank_rsp_idx;
    wire [NUM_BANKS-1:0][TAG_WIDTH-1:0]  per_bank_rsp_tag;
    wire [NUM_BANKS-1:0]                 per_bank_rsp_ready;
    wire dma_rsp_buf_ready;  
    if (DMA_ENABLE) begin : g_dma_enable
        assign dma_bus_if.req_ready = dma_bus_if.req_data.rw || dma_rsp_buf_ready;
        wire dma_rd_fire = dma_bus_if.req_valid && ~dma_bus_if.req_data.rw && dma_rsp_buf_ready;
        VX_pipe_buffer #(
            .DATAW (DMA_TAG_WIDTH)
        ) dma_rsp_buf (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (dma_rd_fire),
            .ready_in  (dma_rsp_buf_ready),
            .data_in   (dma_bus_if.req_data.tag),
            .valid_out (dma_bus_if.rsp_valid),
            .data_out  (dma_bus_if.rsp_data.tag),
            .ready_out (dma_bus_if.rsp_ready)
        );
        reg  [NUM_BANKS-1:0][WORD_WIDTH-1:0] dma_rsp_hold_data_r;
        reg                                  dma_rsp_hold_valid_r;
        wire dma_rsp_consumed = dma_bus_if.rsp_valid && dma_bus_if.rsp_ready;
        always @(posedge clk) begin
            if (reset) begin
                dma_rsp_hold_valid_r <= 1'b0;
            end else if (dma_rsp_consumed) begin
                dma_rsp_hold_valid_r <= 1'b0;
            end else if (dma_bus_if.rsp_valid && ~dma_rsp_hold_valid_r) begin
                dma_rsp_hold_data_r  <= per_bank_rsp_data;
                dma_rsp_hold_valid_r <= 1'b1;
            end
        end
        for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_dma_rsp_data
            assign dma_bus_if.rsp_data.data[i*WORD_WIDTH +: WORD_WIDTH] =
                dma_rsp_hold_valid_r ? dma_rsp_hold_data_r[i] : per_bank_rsp_data[i];
        end
    end else begin : g_no_dma
        assign dma_rsp_buf_ready    = 1'b0;
        assign dma_bus_if.req_ready = 1'b0;
        assign dma_bus_if.rsp_valid = 1'b0;
        assign dma_bus_if.rsp_data  = '0;
    end
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_data_store
        wire bank_rsp_valid, bank_rsp_ready;
        wire dma_wr_b = DMA_ENABLE
                     && dma_bus_if.req_valid
                     && dma_bus_if.req_data.rw
                     && (|dma_bus_if.req_data.byteen[i*WORD_SIZE +: WORD_SIZE]);
        wire dma_rd_b = DMA_ENABLE
                     && dma_bus_if.req_valid
                     && ~dma_bus_if.req_data.rw
                     && dma_rsp_buf_ready;
        wire dma_active = dma_wr_b | dma_rd_b;
        wire lsu_active = per_bank_req_valid[i] && per_bank_req_ready[i];
        wire                       amo_busy;       
        wire                       amo_wb_store;   
        wire [BANK_ADDR_WIDTH-1:0] amo_wb_addr;
        wire [WORD_SIZE-1:0]       amo_wb_byteen;
        wire [WORD_WIDTH-1:0]      amo_wb_data;
        wire                       sc_resolving;   
        wire                       sc_fail;
        wire                       sc_lane_hi;     
        if (AMO_ENABLE != 0) begin : g_amo
            reg                       amo_rd_valid_r;
            reg                       amo_wb_valid_r;
            reg [WORD_WIDTH-1:0]      amo_old_r;
            reg [BANK_ADDR_WIDTH-1:0] amo_wb_addr_r;
            reg [WORD_SIZE-1:0]       amo_wb_byteen_r;
            reg [$bits(amo_op_e)-1:0] amo_wb_op_r;
            reg                       amo_wb_unsigned_r;
            reg [WORD_WIDTH-1:0]      amo_wb_rhs_r;
            wire amo_accept = lsu_active && per_bank_req_amo_valid[i];
            wire is_lr_in = per_bank_req_amo_valid[i]
                         && (amo_op_e'(per_bank_req_amo_op[i]) == AMO_OP_LR);
            wire is_sc_in = per_bank_req_amo_valid[i]
                         && (amo_op_e'(per_bank_req_amo_op[i]) == AMO_OP_SC);
            reg                       res_valid_r;
            reg                       res_is_lr_r;
            reg                       res_is_sc_r;
            reg                       res_is_amo_r;
            reg                       res_is_store_r;
            reg [BANK_ADDR_WIDTH-1:0] res_addr_r;
            reg [HART_ID_WIDTH-1:0]   res_hart_id_r;
            always @(posedge clk) begin
                if (reset) begin
                    res_valid_r <= 1'b0;
                end else begin
                    res_valid_r <= lsu_active;
                end
                if (lsu_active) begin
                    res_is_lr_r    <= is_lr_in;
                    res_is_sc_r    <= is_sc_in;
                    res_is_amo_r   <= per_bank_req_amo_valid[i];
                    res_is_store_r <= per_bank_req_rw[i];
                    res_addr_r     <= per_bank_req_addr[i];
                    res_hart_id_r  <= per_bank_req_amo_hart_id[i];
                end
            end
            wire res_check;
            assign sc_fail = res_is_sc_r && ~res_check;
            assign sc_resolving = res_valid_r && res_is_sc_r;
            if (WORD_WIDTH == 64) begin : g_sc_lane
                reg res_lane_hi_r;
                always @(posedge clk) begin
                    if (lsu_active) begin
                        res_lane_hi_r <= ~per_bank_req_byteen[i][0];
                    end
                end
                assign sc_lane_hi = res_lane_hi_r;
            end else begin : g_sc_lane0
                assign sc_lane_hi = 1'b0;
            end
            wire res_commits_store = res_is_store_r
                                  || (res_is_amo_r && ~res_is_lr_r && ~res_is_sc_r)
                                  || (res_is_sc_r && res_check);
            reg amo_wb_is_lr_r;
            reg amo_wb_sc_fail_r;
            always @(posedge clk) begin
                if (amo_rd_valid_r) begin
                    amo_wb_is_lr_r   <= res_is_lr_r;
                    amo_wb_sc_fail_r <= sc_fail;
                end
            end
            assign amo_wb_store = amo_wb_valid_r && ~amo_wb_is_lr_r && ~amo_wb_sc_fail_r;
            assign amo_busy = amo_rd_valid_r || amo_wb_valid_r;
            always @(posedge clk) begin
                if (reset) begin
                    amo_rd_valid_r <= 1'b0;
                    amo_wb_valid_r <= 1'b0;
                end else begin
                    amo_rd_valid_r <= amo_accept;
                    amo_wb_valid_r <= amo_rd_valid_r;
                end
                if (amo_rd_valid_r) begin
                    amo_old_r <= per_bank_rsp_data[i];
                end
                if (amo_accept) begin
                    amo_wb_addr_r     <= per_bank_req_addr[i];
                    amo_wb_byteen_r   <= per_bank_req_byteen[i];
                    amo_wb_op_r       <= per_bank_req_amo_op[i];
                    amo_wb_unsigned_r <= per_bank_req_amo_unsigned[i];
                    amo_wb_rhs_r      <= per_bank_req_data[i];
                end
            end
            wire [63:0] amo_new_word, amo_ret_word;
            wire [63:0] amo_old_lane, amo_rhs_lane;
            wire [1:0]  amo_width;
            if (WORD_WIDTH == 64) begin : g_amo_lane
                wire lane_hi = ~amo_wb_byteen_r[0];
                assign amo_width    = (&amo_wb_byteen_r) ? 2'd3 : 2'd2;
                assign amo_old_lane = lane_hi ? {32'h0, amo_old_r[63:32]} : amo_old_r;
                assign amo_rhs_lane = lane_hi ? {32'h0, amo_wb_rhs_r[63:32]} : amo_wb_rhs_r;
                assign amo_wb_data  = lane_hi ? {amo_new_word[31:0], 32'h0} : amo_new_word;
            end else begin : g_amo_word
                assign amo_width    = 2'd2;
                assign amo_old_lane = 64'(amo_old_r);
                assign amo_rhs_lane = 64'(amo_wb_rhs_r);
                assign amo_wb_data  = amo_new_word[WORD_WIDTH-1:0];
            end
            VX_amo_unit #(
                .NUM_RES_ENTRIES  ((((4) < (4)) ? (4) : (4))),
                .HOLD_CREDIT_BITS (3),
                .LINE_ADDR_BITS   (BANK_ADDR_WIDTH),
                .DATA_WIDTH       (WORD_WIDTH)
            ) amo_unit (
                .clk              (clk),
                .reset            (reset),
                .pipe_stall       (1'b0),
                .compute_op       (amo_op_e'(amo_wb_op_r)),
                .compute_unsigned (amo_wb_unsigned_r),
                .compute_width    (amo_width),
                .compute_old      (amo_old_lane),
                .compute_rhs      (amo_rhs_lane),
                .compute_cmp      (64'b0),
                .compute_new_word (amo_new_word),
                .compute_ret_word (amo_ret_word),
                .res_reserve      (res_valid_r && res_is_lr_r),
                .res_clear        (res_valid_r && res_is_sc_r),
                .res_invalidate   (res_valid_r && res_commits_store),
                .res_hart_id      (res_hart_id_r),
                .res_line_addr    (res_addr_r),
                .res_line_addr_n  (per_bank_req_addr[i]),
                .res_check        (res_check)
            );
            if (WORD_WIDTH < 64) begin : g_amo_hi_unused
            end
            assign amo_wb_addr   = amo_wb_addr_r;
            assign amo_wb_byteen = amo_wb_byteen_r;
        end else begin : g_no_amo
            assign amo_busy      = 1'b0;
            assign amo_wb_store  = 1'b0;
            assign amo_wb_addr   = '0;
            assign amo_wb_byteen = '0;
            assign amo_wb_data   = '0;
            assign sc_resolving  = 1'b0;
            assign sc_fail       = 1'b0;
            assign sc_lane_hi    = 1'b0;
        end
        wire [BANK_ADDR_WIDTH-1:0] bank_sram_addr;
        wire [WORD_WIDTH-1:0]      bank_sram_wdata;
        wire [WORD_SIZE-1:0]       bank_sram_wren;
        assign bank_sram_addr  = dma_active   ? BANK_ADDR_WIDTH'(dma_bus_if.req_data.addr)
                               : amo_wb_store ? amo_wb_addr
                                              : per_bank_req_addr[i];
        assign bank_sram_wdata = dma_wr_b     ? dma_bus_if.req_data.data[i*WORD_WIDTH +: WORD_WIDTH]
                               : amo_wb_store ? amo_wb_data
                                              : per_bank_req_data[i];
        assign bank_sram_wren  = dma_wr_b     ? dma_bus_if.req_data.byteen[i*WORD_SIZE +: WORD_SIZE]
                               : amo_wb_store ? amo_wb_byteen
                                              : per_bank_req_byteen[i];
        VX_sp_ram #(
            .DATAW (WORD_WIDTH),
            .SIZE  (WORDS_PER_BANK),
            .WRENW (WORD_SIZE),
            .OUT_REG (1),
            .RDW_MODE ("R")
        ) lmem_store (
            .clk   (clk),
            .reset (reset),
            .read  (dma_rd_b || (lsu_active && ~per_bank_req_rw[i])),
            .write (dma_wr_b || amo_wb_store || (lsu_active && per_bank_req_rw[i])),
            .wren  (bank_sram_wren),
            .addr  (bank_sram_addr),
            .wdata (bank_sram_wdata),
            .rdata (per_bank_rsp_data[i])
        );
        reg [BANK_ADDR_WIDTH-1:0] last_wr_addr;
        reg last_wr_valid;
        always @(posedge clk) begin
            if (reset) begin
                last_wr_valid <= 0;
            end else begin
                last_wr_valid <= dma_wr_b || amo_wb_store || (lsu_active && per_bank_req_rw[i]);
            end
            last_wr_addr <= bank_sram_addr;
        end
        wire is_rdw_hazard = last_wr_valid && ~per_bank_req_rw[i] && (per_bank_req_addr[i] == last_wr_addr);
        assign bank_rsp_valid = per_bank_req_valid[i]
                             && ~dma_active
                             && ~amo_busy
                             && ~per_bank_req_rw[i]
                             && ~is_rdw_hazard;
        assign per_bank_req_ready[i] = ~dma_active
                                    && ~amo_busy
                                    && (bank_rsp_ready || per_bank_req_rw[i])
                                    && ~is_rdw_hazard;
        VX_pipe_buffer #(
            .DATAW (REQ_SEL_WIDTH + TAG_WIDTH)
        ) bram_buf (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (bank_rsp_valid),
            .ready_in  (bank_rsp_ready),
            .data_in   ({per_bank_req_idx[i], per_bank_req_tag[i]}),
            .data_out  ({per_bank_rsp_idx[i], per_bank_rsp_tag[i]}),
            .valid_out (per_bank_rsp_valid[i]),
            .ready_out (per_bank_rsp_ready[i])
        );
        wire [WORD_WIDTH-1:0] bank_rsp_word = sc_resolving
                                            ? (sc_lane_hi ? (WORD_WIDTH'(sc_fail) << (WORD_WIDTH/2))
                                                          : WORD_WIDTH'(sc_fail))
                                            : per_bank_rsp_data[i];
        reg  [WORD_WIDTH-1:0] lsu_rsp_hold_data_r;
        reg                   lsu_rsp_hold_valid_r;
        always @(posedge clk) begin
            if (reset) begin
                lsu_rsp_hold_valid_r <= 1'b0;
            end else if (per_bank_rsp_valid[i] && per_bank_rsp_ready[i]) begin
                lsu_rsp_hold_valid_r <= 1'b0;                      
            end else if (per_bank_rsp_valid[i] && ~lsu_rsp_hold_valid_r) begin
                lsu_rsp_hold_data_r  <= bank_rsp_word;             
                lsu_rsp_hold_valid_r <= 1'b1;
            end
        end
        assign bank_lsu_rsp_data[i] = lsu_rsp_hold_valid_r ? lsu_rsp_hold_data_r
                                                           : bank_rsp_word;
    end
    wire [NUM_BANKS-1:0][RSP_DATAW-1:0] per_bank_rsp_data_aos;
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_rsp_data_aos
        assign per_bank_rsp_data_aos[i] = {bank_lsu_rsp_data[i], per_bank_rsp_tag[i]};
    end
    wire [NUM_REQS-1:0]                 rsp_valid_out;
    wire [NUM_REQS-1:0][RSP_DATAW-1:0]  rsp_data_out;
    wire [NUM_REQS-1:0]                 rsp_ready_out;
    VX_stream_xbar #(
        .NUM_INPUTS  (NUM_BANKS),
        .NUM_OUTPUTS (NUM_REQS),
        .DATAW       (RSP_DATAW),
        .ARBITER     ("P"),  
        .OUT_BUF     (OUT_BUF)
    ) rsp_xbar (
        .clk       (clk),
        .reset     (reset),
        . collisions (),
        .sel_in    (per_bank_rsp_idx),
        .valid_in  (per_bank_rsp_valid),
        .data_in   (per_bank_rsp_data_aos),
        .ready_in  (per_bank_rsp_ready),
        .valid_out (rsp_valid_out),
        .data_out  (rsp_data_out),
        .ready_out (rsp_ready_out),
        . sel_out ()
    );
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_lsu_bus_if
        assign lsu_bus_if[i].rsp_valid = rsp_valid_out[i];
        assign lsu_bus_if[i].rsp_data  = rsp_data_out[i];
        assign rsp_ready_out[i] = lsu_bus_if[i].rsp_ready;
    end
endmodule
