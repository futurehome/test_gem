module VX_cache_mshr import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID= "",
    parameter BANK_ID           = 0,
    parameter LINE_SIZE         = 16,          
    parameter SECTOR_SIZE       = LINE_SIZE,   
    parameter NUM_BANKS         = 1,           
    parameter MSHR_SIZE         = 4,           
    parameter DATA_WIDTH        = 1,           
    parameter WRITEBACK         = 0,           
    parameter AMO_ENABLE        = 0,           
    parameter AMO_PASSTHRU      = 0,           
    parameter WORD_SEL_WIDTH    = 1,           
    parameter MSHR_ADDR_WIDTH   = (((MSHR_SIZE) > 1) ? $clog2(MSHR_SIZE) : 1)
) (
    input wire clk,
    input wire reset,
    input wire[(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0]     deq_req_uuid,
    input wire[(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0]     alc_req_uuid,
    input wire[(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0]     fin_req_uuid,
    input wire                          fill_valid,
    input wire [MSHR_ADDR_WIDTH-1:0]    fill_id,
    output wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] fill_addr,
    output wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] fill_sector,
    input wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] probe_addr,
    output wire                         probe_pending_ld,
    output wire                         probe_pending_amo,
    output wire                         probe_any_ld,
    output wire                         probe_any_amo,
    output wire                         persist_ld,
    output wire                         persist_amo,
    output wire                         dequeue_valid,
    output wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] dequeue_addr,
    output wire                         dequeue_rw,
    output wire [DATA_WIDTH-1:0]        dequeue_data,
    output wire [MSHR_ADDR_WIDTH-1:0]   dequeue_id,
    input wire                          dequeue_ready,
    input wire                          allocate_valid,
    input wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] allocate_addr,
    input wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] allocate_sector,
    input wire [WORD_SEL_WIDTH-1:0]     allocate_word_idx,
    input wire                          allocate_rw,
    input wire                          allocate_is_amo,  
    input wire [DATA_WIDTH-1:0]         allocate_data,
    output wire [MSHR_ADDR_WIDTH-1:0]   allocate_id,
    output wire                         allocate_pending,
    output wire                         allocate_pending_wr,
    output wire                         allocate_pending_ovl,
    output wire [MSHR_ADDR_WIDTH-1:0]   allocate_previd,
    output wire                         allocate_ready,
    input wire                          finalize_valid,
    input wire                          finalize_is_release,
    input wire                          finalize_is_pending,
    input wire [MSHR_ADDR_WIDTH-1:0]    finalize_previd,
    input wire [MSHR_ADDR_WIDTH-1:0]    finalize_id,
    output wire                         empty
);
    reg [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] addr_table [0:MSHR_SIZE-1];
    reg [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_table [0:MSHR_SIZE-1];
    reg [WORD_SEL_WIDTH-1:0] word_table [0:MSHR_SIZE-1];
    reg [MSHR_ADDR_WIDTH-1:0] next_index [0:MSHR_SIZE-1];
    reg [MSHR_SIZE-1:0] valid_table, valid_table_n;
    reg [MSHR_SIZE-1:0] next_table, next_table_x, next_table_n;
    reg [MSHR_SIZE-1:0] write_table;
    wire [MSHR_SIZE-1:0] amo_mask;
    reg allocate_rdy, allocate_rdy_n;
    reg [MSHR_ADDR_WIDTH-1:0] allocate_id_r, allocate_id_n;
    reg dequeue_val, dequeue_val_n;
    reg [MSHR_ADDR_WIDTH-1:0] dequeue_id_r, dequeue_id_n;
    wire [MSHR_ADDR_WIDTH-1:0] prev_idx;
    wire allocate_fire = allocate_valid && allocate_ready;
    wire dequeue_fire = dequeue_valid && dequeue_ready;
    wire [MSHR_SIZE-1:0] addr_matches;
    for (genvar i = 0; i < MSHR_SIZE; ++i) begin : g_addr_matches
        assign addr_matches[i] = valid_table[i] && (addr_table[i] == allocate_addr)
                              && (sector_table[i] == allocate_sector) && ~amo_mask[i]
                              && ~(dequeue_fire && (dequeue_id == MSHR_ADDR_WIDTH'(i)))
                              && ~(finalize_valid && finalize_is_release && (finalize_id == MSHR_ADDR_WIDTH'(i)));
    end
    wire [MSHR_SIZE-1:0] dequeue_free_oh, finalize_free_oh, allocate_set_oh;
    for (genvar i = 0; i < MSHR_SIZE; ++i) begin : g_free_delta
        assign dequeue_free_oh[i]  = dequeue_fire && (dequeue_id == MSHR_ADDR_WIDTH'(i));
        assign finalize_free_oh[i] = finalize_valid && finalize_is_release && (finalize_id == MSHR_ADDR_WIDTH'(i));
        assign allocate_set_oh[i]  = allocate_fire && (allocate_id == MSHR_ADDR_WIDTH'(i));
    end
    wire [MSHR_SIZE-1:0] free_set = (~valid_table | dequeue_free_oh | finalize_free_oh) & ~allocate_set_oh;
    VX_priority_encoder #(
        .N (MSHR_SIZE)
    ) allocate_sel (
        .data_in   (free_set),
        .index_out (allocate_id_n),
        .valid_out (allocate_rdy_n),
        . onehot_out ()
    );
    VX_priority_encoder #(
        .N (MSHR_SIZE)
    ) prev_sel (
        .data_in (addr_matches & ~next_table_x),
        .index_out (prev_idx),
        . valid_out (),
        . onehot_out ()
    );
    always @(*) begin
        valid_table_n = valid_table;
        next_table_x  = next_table;
        dequeue_val_n = dequeue_val;
        dequeue_id_n  = dequeue_id;
        if (fill_valid) begin
            dequeue_val_n = 1;
            dequeue_id_n = fill_id;
        end
        if (dequeue_fire) begin
            valid_table_n[dequeue_id] = 0;
            if (next_table[dequeue_id]) begin
                dequeue_id_n = next_index[dequeue_id];
            end else if (finalize_valid && finalize_is_pending && (finalize_previd == dequeue_id)) begin
                dequeue_id_n = finalize_id;
            end else begin
                dequeue_val_n = 0;
            end
        end
        if (finalize_valid) begin
            if (finalize_is_release) begin
                valid_table_n[finalize_id] = 0;
            end
            if (finalize_is_pending) begin
                next_table_x[finalize_previd] = 1;
            end
        end
        next_table_n = next_table_x;
        if (allocate_fire) begin
            valid_table_n[allocate_id] = 1;
            next_table_n[allocate_id] = 0;
        end
    end
    always @(posedge clk) begin
        if (reset) begin
            valid_table  <= '0;
            allocate_rdy <= 0;
            dequeue_val  <= 0;
        end else begin
            valid_table  <= valid_table_n;
            allocate_rdy <= allocate_rdy_n;
            dequeue_val  <= dequeue_val_n;
        end
        if (allocate_fire) begin
            addr_table[allocate_id] <= allocate_addr;
            sector_table[allocate_id] <= allocate_sector;
            word_table[allocate_id] <= allocate_word_idx;
            write_table[allocate_id] <= allocate_rw;
        end
        if (finalize_valid && finalize_is_pending) begin
            next_index[finalize_previd] <= finalize_id;
        end
        dequeue_id_r  <= dequeue_id_n;
        allocate_id_r <= allocate_id_n;
        next_table    <= next_table_n;
    end
    VX_dp_ram #(
        .DATAW (DATA_WIDTH),
        .SIZE  (MSHR_SIZE),
        .OUT_REG (1),
        .RDW_MODE ("W")
    ) mshr_store (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (allocate_valid),
        .wren  (1'b1),
        .waddr (allocate_id_r),
        .wdata (allocate_data),
        .raddr (dequeue_id_n),
        .rdata (dequeue_data)
    );
    assign fill_addr = addr_table[fill_id];
    assign fill_sector = sector_table[fill_id];
    if (AMO_ENABLE != 0) begin : g_amo
        reg [MSHR_SIZE-1:0] amo_table;
        reg [MSHR_SIZE-1:0] persisted_table;
        always @(posedge clk) begin
            if (reset) begin
                amo_table <= '0;
            end else if (allocate_fire) begin
                amo_table[allocate_id] <= allocate_is_amo;
            end
        end
        always @(posedge clk) begin
            if (reset) begin
                persisted_table <= '0;
            end else begin
                if (allocate_fire) begin
                    persisted_table[allocate_id] <= 1'b0;
                end
                if (finalize_valid && ~finalize_is_release) begin
                    persisted_table[finalize_id] <= 1'b1;
                end
            end
        end
        assign amo_mask = (AMO_PASSTHRU != 0) ? amo_table : '0;
        wire [MSHR_SIZE-1:0] probe_ld, probe_amo;
        for (genvar i = 0; i < MSHR_SIZE; ++i) begin : g_probe_matches
            wire addr_match = valid_table[i] && persisted_table[i] && (addr_table[i] == probe_addr);
            assign probe_ld[i]  = addr_match && ~amo_table[i];
            assign probe_amo[i] = addr_match && amo_table[i];
        end
        VX_reduce_tree #(
            .IN_W  (1),
            .OUT_W (1),
            .N     (MSHR_SIZE),
            .OP    ("|")
        ) probe_ld_reduce (
            .data_in  (probe_ld),
            .data_out (probe_pending_ld)
        );
        VX_reduce_tree #(
            .IN_W  (1),
            .OUT_W (1),
            .N     (MSHR_SIZE),
            .OP    ("|")
        ) probe_amo_reduce (
            .data_in  (probe_amo),
            .data_out (probe_pending_amo)
        );
        assign probe_any_ld  = |(valid_table & persisted_table & ~amo_table);
        assign probe_any_amo = |(valid_table & persisted_table &  amo_table);
        assign persist_ld  = finalize_valid && ~finalize_is_release && ~amo_table[finalize_id];
        assign persist_amo = finalize_valid && ~finalize_is_release &&  amo_table[finalize_id];
    end else begin : g_no_amo
        assign amo_mask = '0;
        assign probe_pending_ld  = 1'b0;
        assign probe_pending_amo = 1'b0;
        assign {probe_any_ld, probe_any_amo, persist_ld, persist_amo} = '0;
    end
    assign allocate_ready = allocate_rdy;
    assign allocate_id = allocate_id_r;
    assign allocate_previd = prev_idx;
    if (WRITEBACK) begin : g_pending_wb
        assign allocate_pending = |addr_matches;
    end else begin : g_pending_wt
        assign allocate_pending = |(addr_matches & ~write_table);
    end
    wire [MSHR_SIZE-1:0] word_matches;
    for (genvar i = 0; i < MSHR_SIZE; ++i) begin : g_word_matches
        assign word_matches[i] = (word_table[i] == allocate_word_idx);
    end
    assign allocate_pending_wr  = |(addr_matches & write_table & word_matches);
    assign allocate_pending_ovl = |(addr_matches & word_matches);
    assign dequeue_valid = dequeue_val;
    reg [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] dequeue_addr_r;
    reg dequeue_rw_r;
    always @(posedge clk) begin
        dequeue_addr_r <= addr_table[dequeue_id_n];
        dequeue_rw_r   <= write_table[dequeue_id_n];
    end
    assign dequeue_addr  = dequeue_addr_r;
    assign dequeue_rw    = dequeue_rw_r;
    assign dequeue_id    = dequeue_id_r;
    assign empty = ~(| valid_table);
endmodule
