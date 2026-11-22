module VX_cache_bank import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID= "",
    parameter BANK_ID           = 0,
    parameter NUM_REQS          = 1,
    parameter CACHE_SIZE        = 1024,      
    parameter LINE_SIZE         = 16,        
    parameter NUM_BANKS         = 1,
    parameter NUM_WAYS          = 1,
    parameter WORD_SIZE         = 4,         
    parameter SECTOR_SIZE       = LINE_SIZE, 
    parameter CRSQ_SIZE         = 0,         
    parameter MSHR_SIZE         = 1,         
    parameter MRSQ_SIZE         = 1,         
    parameter MREQ_SIZE         = 0,         
    parameter WRITE_ENABLE      = 1,
    parameter WRITEBACK         = 0,
    parameter DIRTY_BYTES       = 0,
    parameter REPL_POLICY       = 1,
    parameter TAG_WIDTH         = UUID_WIDTH + 1,
    parameter CORE_OUT_BUF      = 0,
    parameter MEM_OUT_BUF       = 0,
    parameter IS_LLC            = 0,         
    parameter AMO_ENABLE        = 0,         
    parameter LATENCY           = 2,         
    parameter MSHR_ADDR_WIDTH   = (((MSHR_SIZE) > 1) ? $clog2(MSHR_SIZE) : 1),
    parameter MEM_TAG_WIDTH     = UUID_WIDTH + MSHR_ADDR_WIDTH,
    parameter REQ_SEL_WIDTH     = ((($clog2(NUM_REQS)) > 0) ? ($clog2(NUM_REQS)) : 1),
    parameter WORD_SEL_WIDTH    = ((($clog2((LINE_SIZE / WORD_SIZE))) > 0) ? ($clog2((LINE_SIZE / WORD_SIZE))) : 1)
) (
    input wire clk,
    input wire reset,
    input wire                          core_req_valid,
    input wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] core_req_addr,
    input wire                          core_req_rw,
    input wire [WORD_SEL_WIDTH-1:0]     core_req_wsel,
    input wire [WORD_SIZE-1:0]          core_req_byteen,
    input wire [(8 * WORD_SIZE)-1:0]     core_req_data,
    input wire [TAG_WIDTH-1:0]          core_req_tag,
    input wire [REQ_SEL_WIDTH-1:0]      core_req_idx,
    input wire [(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0] core_req_attr,
    output wire                         core_req_ready,
    output wire                         core_rsp_valid,
    output wire [(8 * WORD_SIZE)-1:0]    core_rsp_data,
    output wire [TAG_WIDTH-1:0]         core_rsp_tag,
    output wire [REQ_SEL_WIDTH-1:0]     core_rsp_idx,
    input  wire                         core_rsp_ready,
    output wire                         mem_req_valid,
    output wire [((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1:0] mem_req_addr,
    output wire                         mem_req_rw,
    output wire [SECTOR_SIZE-1:0]       mem_req_byteen,
    output wire [(8 * SECTOR_SIZE)-1:0]  mem_req_data,
    output wire [MEM_TAG_WIDTH-1:0]     mem_req_tag,
    output wire [(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0] mem_req_attr,
    input  wire                         mem_req_ready,
    input wire                          mem_rsp_valid,
    input wire [(8 * SECTOR_SIZE)-1:0]   mem_rsp_data,
    input wire [MEM_TAG_WIDTH-1:0]      mem_rsp_tag,
    output wire                         mem_rsp_ready,
    input wire                          flush_begin,
    input wire [(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0]    flush_uuid,
    output wire                         flush_end
);
    localparam PIPELINE_STAGES = LATENCY;
    localparam PIPE_EX = LATENCY - 2;        
    localparam MREQ_QUEUE_SIZE = 1 << $clog2((((2 * PIPELINE_STAGES) > (WRITEBACK ? MSHR_SIZE : 0)) ? (2 * PIPELINE_STAGES) : (WRITEBACK ? MSHR_SIZE : 0)) + MREQ_SIZE);
    localparam CRSQ_QUEUE_SIZE = 1 << $clog2(2 + CRSQ_SIZE);
    typedef struct packed {
        logic                           valid, is_init, is_fill, is_flush, is_creq, is_replay, is_passthru_fill, rw;
        logic [(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0] attr;
        logic [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0]   way_idx;      
        logic [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] addr;
        logic [WORD_SIZE-1:0]           byteen;
        logic [WORD_SEL_WIDTH-1:0]      word_idx;
        logic [REQ_SEL_WIDTH-1:0]       req_idx;
        logic [TAG_WIDTH-1:0]           tag;
        logic [MSHR_ADDR_WIDTH-1:0]     mshr_id;      
        amo_req_t                       amo;
    } req_t;
    typedef struct packed {             
        logic                          is_hit, is_dirty, mshr_pending;
        logic                          is_refill;  
        logic [(LINE_SIZE / SECTOR_SIZE)-1:0] evict_dirty_mask;  
        logic [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0]   evict_tag;
        logic [MSHR_ADDR_WIDTH-1:0]    mshr_previd;
    } lookup_t;
    typedef struct packed {             
        req_t                          req;
        logic [(8 * WORD_SIZE)-1:0]     wdata;
        logic [NUM_WAYS-1:0]           tag_matches;
    } data_t;
    typedef struct packed {             
        req_t                          req;
        lookup_t                       lk;
    } commit_t;
    data_t   sel_req, st0, dat_in, stD;    
    commit_t cmt_in, st1, stC;             
    lookup_t lk_st0;                       
    wire crsp_queue_stall, mshr_alm_full;
    wire mshr_allocate_st0, fill_inflight;
    (* max_fanout = 64 *) wire pipe_stall;
    wire mshr_valid_empty;
    wire mshr_probe_pending_ld, mshr_probe_pending_amo;
    wire mshr_any_ld, mshr_any_amo, mshr_persist_ld, mshr_persist_amo;
    wire mreq_queue_empty, mreq_queue_alm_full;
    wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] mem_rsp_addr;
    wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] mem_rsp_sector;  
    wire [MSHR_ADDR_WIDTH-1:0] mshr_alloc_id, mshr_previd;
    wire mshr_pending_raw;
    wire mshr_pending_wr_raw;
    wire mshr_pending_ovl_raw;
    wire                           replay_valid, replay_ready, replay_rw;
    wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] replay_addr;
    wire [WORD_SEL_WIDTH-1:0]      replay_wsel;
    wire [WORD_SIZE-1:0]           replay_byteen;
    wire [(8 * WORD_SIZE)-1:0]      replay_data;
    wire [TAG_WIDTH-1:0]           replay_tag;
    wire [REQ_SEL_WIDTH-1:0]       replay_idx;
    wire [MSHR_ADDR_WIDTH-1:0]     replay_id;
    amo_req_t                      replay_amo;
    wire                          amo_hit_st1, amo_commit_busy, amo_chain_stall, amo_wb_pending, amo_wbq_full;
    wire [(8 * WORD_SIZE)-1:0]     amo_rsp_data;
    wire [WORD_SIZE-1:0]          amo_rd_fwd_mask;
    wire [(8 * WORD_SIZE)-1:0]     amo_rd_fwd_data;
    wire [(8 * WORD_SIZE)-1:0]     read_word_fwd_stc;
    wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] amo_wb_addr;
    wire [WORD_SEL_WIDTH-1:0]     amo_wb_word_idx;
    wire [WORD_SIZE-1:0]          amo_wb_byteen;
    wire [(8 * WORD_SIZE)-1:0]     amo_wb_data;
    wire [TAG_WIDTH-1:0]          amo_wb_tag;
    wire [REQ_SEL_WIDTH-1:0]      amo_wb_idx;
    wire [(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0] amo_wb_attr;
    wire                          is_amo_fwd_st0, is_amo_fwd_st1, is_amo_replay_st1;
    wire                          is_passthru_fill_sel, req_input_defer;
    wire [(8 * WORD_SIZE)-1:0]     amo_ptw_word_st1;
    wire flush_valid, flush_ready, init_valid;
    wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] flush_sel;
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] flush_way;
    wire fwd_head, fwd_fire, fwd_pending;
    wire [(8 * WORD_SIZE)-1:0] fwd_word;
    reg [(8 * SECTOR_SIZE)-1:0] fbuf_data_r;
    reg [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] fbuf_addr_r;
    amo_req_t core_req_amo;
    assign core_req_amo = AMO_ENABLE ? amo_req_t'(core_req_attr[MEM_ATTR_AMO_OFFS +: AMO_REQ_BITS])
                                     : amo_req_t'('0);
    wire do_init_st0  = st0.req.valid && st0.req.is_init;
    wire do_flush_st0 = st0.req.valid && st0.req.is_flush;
    wire do_read_st0  = st0.req.valid && st0.req.is_creq && ~st0.req.rw;
    wire do_write_st0 = st0.req.valid && st0.req.is_creq && st0.req.rw;
    wire do_fill_st0  = st0.req.valid && st0.req.is_fill;
    wire do_lookup_st0 = do_read_st0 || do_write_st0;
    wire do_read_st1  = st1.req.valid && st1.req.is_creq && ~st1.req.rw;
    wire do_write_st1 = st1.req.valid && st1.req.is_creq && st1.req.rw;
    wire do_lookup_st1 = do_read_st1 || do_write_st1;
    wire do_read_stc  = stC.req.valid && stC.req.is_creq && ~stC.req.rw;
    wire do_write_stc = stC.req.valid && stC.req.is_creq && stC.req.rw;
    wire do_init_std  = stD.req.valid && stD.req.is_init;
    wire do_fill_std  = stD.req.valid && stD.req.is_fill;
    wire do_flush_std = stD.req.valid && stD.req.is_flush;
    wire do_read_std  = stD.req.valid && stD.req.is_creq && ~stD.req.rw;
    wire do_write_std = stD.req.valid && stD.req.is_creq && stD.req.rw;
    wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] line_idx_st0 = st0.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0];
    wire [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0]  line_tag_st0 = st0.req.addr[((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1 : $clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))];
    wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_idx_st0;
    if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_sector_idx
        assign sector_idx_st0 = st0.req.word_idx[$clog2((LINE_SIZE / WORD_SIZE))-1 -: $clog2((LINE_SIZE / SECTOR_SIZE))];
    end else begin : g_sector_idx0
        assign sector_idx_st0 = '0;
    end
    wire [(8 * WORD_SIZE)-1:0]    write_word_st0 = st0.wdata;
    wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] addr_stc = stC.req.addr;
    wire pipe_inflight;
    if (PIPE_EX == 0) begin : g_no_bubble_occ
        assign pipe_inflight = st0.req.valid || st1.req.valid;
    end else begin : g_bubble_occ
        reg [PIPE_EX-1:0] commit_valid;
        always @(posedge clk) begin
            if (reset) begin
                commit_valid <= '0;
            end else if (~pipe_stall) begin
                commit_valid[0] <= st1.req.valid;
                for (int i = 1; i < PIPE_EX; ++i) begin
                    commit_valid[i] <= commit_valid[i-1];
                end
            end
        end
        assign pipe_inflight = st0.req.valid || st1.req.valid || (| commit_valid);
    end
    wire no_pending_req = ~pipe_inflight && mreq_queue_empty && ~amo_commit_busy;
    VX_cache_flush #(
        .BANK_ID    (BANK_ID),
        .CACHE_SIZE (CACHE_SIZE),
        .LINE_SIZE  (LINE_SIZE),
        .NUM_BANKS  (NUM_BANKS),
        .NUM_WAYS   (NUM_WAYS),
        .WRITEBACK  (WRITEBACK)
    ) cache_flush (
        .clk         (clk),
        .reset       (reset),
        .flush_begin (flush_begin),
        .flush_end   (flush_end),
        .flush_init  (init_valid),
        .flush_valid (flush_valid),
        .flush_line  (flush_sel),
        .flush_way   (flush_way),
        .flush_ready (flush_ready),
        .mshr_empty  (mshr_valid_empty),
        .bank_empty  (no_pending_req)
    );
    wire wb_hold;
    assign pipe_stall = crsp_queue_stall || amo_chain_stall || wb_hold;
    wire replay_link_hold = replay_valid && mshr_allocate_st0 && ~pipe_stall
                         && (st0.req.addr == replay_addr)
                         && (replay_rw || st0.req.rw)
                         && (replay_wsel == st0.req.word_idx);
    wire replay_mux    = replay_valid && ~fwd_head && ~replay_link_hold;
    wire fill_mux      = mem_rsp_valid && ~fwd_pending && ~fill_inflight && ~replay_link_hold && ~amo_wbq_full;
    wire replay_grant  = ~init_valid;
    wire replay_enable = replay_grant && replay_mux;
    wire fill_grant    = replay_grant && ~replay_enable;
    wire fill_enable   = fill_grant && fill_mux;
    wire flush_grant   = fill_grant && ~fill_enable;
    wire flush_enable  = flush_grant && flush_valid;
    wire creq_grant    = flush_grant && ~flush_enable;
    wire amo_creq_path = core_req_valid && ~amo_commit_busy && ~req_input_defer;
    wire amo_wb_path   = amo_wb_pending && ~amo_hit_st1;
    wire creq_enable   = creq_grant && (amo_creq_path || amo_wb_path);
    assign replay_ready   = replay_grant && ~fwd_head && ~replay_link_hold && ~(!WRITEBACK && replay_rw && mreq_queue_alm_full) && ~pipe_stall;
    assign mem_rsp_ready  = fill_grant && ~fwd_pending && ~fill_inflight && ~replay_link_hold && ~amo_wbq_full && ~(WRITEBACK && mreq_queue_alm_full) && ~pipe_stall;
    assign flush_ready    = flush_grant && ~(WRITEBACK && mreq_queue_alm_full) && ~pipe_stall;
    assign core_req_ready = creq_grant && ~mreq_queue_alm_full && ~mshr_alm_full && ~pipe_stall
                         && ~amo_commit_busy && ~req_input_defer;
    wire init_fire    = init_valid;
    wire replay_fire  = replay_valid && replay_ready;
    wire mem_rsp_fire = mem_rsp_valid && mem_rsp_ready;
    wire flush_fire   = flush_valid && flush_ready;
    wire amo_wb_fire   = amo_wb_path && creq_grant && ~mreq_queue_alm_full && ~mshr_alm_full && ~pipe_stall;
    wire core_req_fire = (amo_creq_path || amo_wb_path) && creq_grant
                       && ~mreq_queue_alm_full && ~mshr_alm_full && ~pipe_stall;
    wire [MSHR_ADDR_WIDTH-1:0] mem_rsp_id = mem_rsp_tag[MSHR_ADDR_WIDTH-1:0];
    if (PIPE_EX > 0) begin : g_fill_inflight
        reg [PIPE_EX-1:0] fill_busy;
        always @(posedge clk) begin
            if (reset) begin
                fill_busy <= '0;
            end else if (~pipe_stall) begin
                fill_busy <= PIPE_EX'({fill_busy, (mem_rsp_fire && ~is_passthru_fill_sel)});
            end
        end
        assign fill_inflight = (| fill_busy);
    end else begin : g_no_fill_inflight
        assign fill_inflight = 1'b0;
    end
    wire [WORD_SEL_WIDTH-1:0] fill_word_idx;
    if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_fill_word_idx
        assign fill_word_idx = WORD_SEL_WIDTH'(mem_rsp_sector) << ($clog2((LINE_SIZE / WORD_SIZE)) - $clog2((LINE_SIZE / SECTOR_SIZE)));
    end else begin : g_fill_word_idx0
        assign fill_word_idx = '0;
    end
    wire [TAG_WIDTH-1:0] mem_rsp_tag_s;
    if (TAG_WIDTH > MEM_TAG_WIDTH) begin : g_mem_rsp_tag_s_pad
        assign mem_rsp_tag_s = {mem_rsp_tag, (TAG_WIDTH-MEM_TAG_WIDTH)'(1'b0)};
    end else begin : g_mem_rsp_tag_s_cut
        assign mem_rsp_tag_s = mem_rsp_tag[MEM_TAG_WIDTH-1 -: TAG_WIDTH];
    end
    wire [TAG_WIDTH-1:0] flush_tag;
    if (UUID_WIDTH != 0) begin : g_flush_tag_uuid
        if (TAG_WIDTH > UUID_WIDTH) begin : g_pad
            assign flush_tag = {flush_uuid, (TAG_WIDTH-UUID_WIDTH)'(1'b0)};
        end else begin : g_cut
            assign flush_tag = flush_uuid[UUID_WIDTH-1 -: TAG_WIDTH];
        end
    end else begin : g_flush_tag_0
        assign flush_tag = '0;
    end
    wire [(8 * WORD_SIZE)-1:0] wdata_sel;
    if (WRITE_ENABLE) begin : g_wdata_sel
        assign wdata_sel = replay_mux ? replay_data
                         : (amo_wb_pending ? amo_wb_data : core_req_data);
    end else begin : g_wdata_sel_ro
        assign wdata_sel = '0;
    end
    always @(*) begin
        sel_req = '0;
        sel_req.req.valid    = init_fire || replay_fire || mem_rsp_fire || flush_fire || core_req_fire;
        sel_req.req.is_init  = init_valid;
        sel_req.req.is_fill  = fill_enable;
        sel_req.req.is_flush = flush_enable;
        sel_req.req.is_creq  = creq_enable || replay_enable;
        sel_req.req.is_replay = replay_enable;
        sel_req.req.is_passthru_fill = is_passthru_fill_sel;
        sel_req.req.rw       = replay_mux ? replay_rw : (amo_wb_pending ? 1'b1 : core_req_rw);
        sel_req.req.attr     = amo_wb_pending ? amo_wb_attr : (core_req_valid ? core_req_attr : '0);
        sel_req.req.way_idx  = flush_way;
        sel_req.req.addr     = (init_valid | flush_valid) ? ((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))'(flush_sel)
                             : (replay_mux ? replay_addr : (fill_mux ? mem_rsp_addr
                             : (amo_wb_pending ? amo_wb_addr : core_req_addr)));
        sel_req.req.byteen   = replay_mux ? replay_byteen : (amo_wb_pending ? amo_wb_byteen : core_req_byteen);
        sel_req.req.word_idx = replay_mux ? replay_wsel
                             : (fill_mux ? fill_word_idx
                             : (amo_wb_pending ? amo_wb_word_idx : core_req_wsel));
        sel_req.req.req_idx  = replay_mux ? replay_idx : (amo_wb_pending ? amo_wb_idx : core_req_idx);
        sel_req.req.tag      = (init_valid | flush_valid) ? (flush_valid ? flush_tag : '0)
                             : (replay_mux ? replay_tag : (fill_mux ? mem_rsp_tag_s
                             : (amo_wb_pending ? amo_wb_tag : core_req_tag)));
        sel_req.req.mshr_id  = replay_id;
        sel_req.req.amo      = replay_mux ? replay_amo : (amo_wb_pending ? amo_req_t'('0)
                             : (core_req_valid ? core_req_amo : amo_req_t'('0)));
        sel_req.wdata        = wdata_sel;
    end
    wire [(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0] req_uuid_sel, req_uuid_st0, req_uuid_st1, req_uuid_stc;
    if (UUID_WIDTH != 0) begin : g_req_uuid
        assign req_uuid_sel = sel_req.req.tag[TAG_WIDTH-1 -: UUID_WIDTH];
        assign req_uuid_st0 = st0.req.tag[TAG_WIDTH-1 -: UUID_WIDTH];
        assign req_uuid_st1 = st1.req.tag[TAG_WIDTH-1 -: UUID_WIDTH];
        assign req_uuid_stc = stC.req.tag[TAG_WIDTH-1 -: UUID_WIDTH];
    end else begin : g_req_uuid_0
        assign {req_uuid_sel, req_uuid_st0, req_uuid_st1, req_uuid_stc} = '0;
    end
    VX_pipe_register #(
        .DATAW  ($bits(data_t)),
        .RESETW (1)
    ) reg_s0 (
        .clk      (clk),
        .reset    (reset),
        .enable   (~pipe_stall),
        .data_in  (sel_req),
        .data_out (st0)
    );
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] victim_way;
    wire [NUM_WAYS-1:0] tag_matches_st0;
    wire [NUM_WAYS-1:0] line_present_st0;
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] hit_idx_st0;
    wire evict_dirty_st0;
    wire [(LINE_SIZE / SECTOR_SIZE)-1:0] evict_dirty_mask_st0;
    wire [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0] evict_tag_st0;
    wire line_present_any_st0 = ((LINE_SIZE / SECTOR_SIZE) > 1) && (| line_present_st0);
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] present_way_st0;
    VX_onehot_encoder #(
        .N (NUM_WAYS)
    ) present_way_enc (
        .data_in  (line_present_st0),
        .data_out (present_way_st0),
        . valid_out ()
    );
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] fill_way_st0 = line_present_any_st0 ? present_way_st0 : victim_way;
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] evict_way_st0 = st0.req.is_fill ? fill_way_st0 : st0.req.way_idx;
    wire [NUM_WAYS-1:0] victim_way_oh = NUM_WAYS'(1'b1) << victim_way;
    wire [NUM_WAYS-1:0] fill_way_oh_st0 = line_present_any_st0 ? line_present_st0 : victim_way_oh;
    VX_cache_repl #(
        .CACHE_SIZE  (CACHE_SIZE),
        .LINE_SIZE   (LINE_SIZE),
        .NUM_BANKS   (NUM_BANKS),
        .NUM_WAYS    (NUM_WAYS),
        .REPL_POLICY (REPL_POLICY)
    ) cache_repl (
        .clk          (clk),
        .reset        (reset),
        .stall        (pipe_stall),
        .init         (do_init_st0),
        .lookup_valid (do_lookup_st1 && ~pipe_stall),
        .lookup_hit   (st1.lk.is_hit),
        .lookup_line  (st1.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]),
        .lookup_way   (st1.req.way_idx),
        .repl_valid   (do_fill_st0 && ~st0.req.is_passthru_fill && ~pipe_stall),
        .repl_line    (line_idx_st0),
        .repl_line_n  (sel_req.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]),
        .repl_way     (victim_way)
    );
    VX_cache_tags #(
        .CACHE_SIZE (CACHE_SIZE),
        .LINE_SIZE  (LINE_SIZE),
        .NUM_BANKS  (NUM_BANKS),
        .NUM_WAYS   (NUM_WAYS),
        .WORD_SIZE  (WORD_SIZE),
        .SECTOR_SIZE(SECTOR_SIZE),
        .WRITEBACK  (WRITEBACK),
        .AMO_ENABLE ((AMO_ENABLE != 0) && (IS_LLC == 0))
    ) cache_tags (
        .clk         (clk),
        .reset       (reset),
        .stall       (pipe_stall),
        .init        (do_init_st0),
        .flush       (do_flush_st0 && ~pipe_stall),
        .fill        (do_fill_st0 && ~st0.req.is_passthru_fill && ~pipe_stall),
        .read        (do_read_st0 && ~pipe_stall),
        .write       (do_write_st0 && ~pipe_stall),
        .invalidate  (is_amo_fwd_st0 && lk_st0.is_hit && ~pipe_stall),
        .line_idx    (line_idx_st0),
        .line_idx_n  (sel_req.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]),
        .line_tag    (line_tag_st0),
        .sector_idx  (sector_idx_st0),
        .evict_way   (evict_way_st0),
        .fill_way_oh (fill_way_oh_st0),
        .tag_matches (tag_matches_st0),
        .line_present (line_present_st0),
        .evict_dirty (evict_dirty_st0),
        .evict_dirty_mask (evict_dirty_mask_st0),
        .evict_tag   (evict_tag_st0)
    );
    VX_onehot_encoder #(
        .N (NUM_WAYS)
    ) way_idx_enc (
        .data_in  (tag_matches_st0),
        .data_out (hit_idx_st0),
        . valid_out ()
    );
    wire creq_hit_order_hazard_st0 = st0.req.is_creq && ~st0.req.is_replay
                                  && mshr_pending_raw
                                  && (mshr_pending_wr_raw || (st0.req.rw && mshr_pending_ovl_raw))
                                  && ~is_amo_fwd_st0
                                  && ~((AMO_ENABLE != 0) && st0.req.amo.amo_valid);
    always @(*) begin
        lk_st0 = '0;
        lk_st0.is_hit       = (| tag_matches_st0) && ~creq_hit_order_hazard_st0;
        lk_st0.is_dirty     = evict_dirty_st0;
        lk_st0.is_refill    = st0.req.is_fill && line_present_any_st0;
        lk_st0.evict_dirty_mask = evict_dirty_mask_st0;
        lk_st0.evict_tag    = evict_tag_st0;
        lk_st0.mshr_previd  = mshr_previd;
        lk_st0.mshr_pending = mshr_pending_raw && ~is_amo_fwd_st0;
    end
    always @(*) begin
        dat_in = st0;
        dat_in.req.way_idx = evict_way_st0;
        dat_in.tag_matches = tag_matches_st0 & {NUM_WAYS{~creq_hit_order_hazard_st0}};
    end
    always @(*) begin
        cmt_in.req = st0.req;
        cmt_in.req.way_idx = st0.req.is_creq ? hit_idx_st0 : evict_way_st0;
        cmt_in.req.mshr_id = st0.req.is_replay ? st0.req.mshr_id : mshr_alloc_id;
        cmt_in.lk = lk_st0;
    end
    VX_pipe_register #(
        .DATAW  ($bits(data_t)),
        .RESETW (1),
        .DEPTH  (PIPE_EX)
    ) reg_dat (
        .clk      (clk),
        .reset    (reset),
        .enable   (~pipe_stall),
        .data_in  (dat_in),
        .data_out (stD)
    );
    VX_pipe_register #(
        .DATAW  ($bits(commit_t)),
        .RESETW (1)
    ) reg_s1 (
        .clk      (clk),
        .reset    (reset),
        .enable   (~pipe_stall),
        .data_in  (cmt_in),
        .data_out (st1)
    );
    VX_pipe_register #(
        .DATAW  ($bits(commit_t)),
        .RESETW (1),
        .DEPTH  (PIPE_EX)
    ) reg_cmt (
        .clk      (clk),
        .reset    (reset),
        .enable   (~pipe_stall),
        .data_in  (st1),
        .data_out (stC)
    );
    wire eff_hit_stc = stC.lk.is_hit || is_amo_replay_st1;
    wire[(LINE_SIZE / WORD_SIZE)-1:0][(8 * WORD_SIZE)-1:0] read_data_stc;
    wire [LINE_SIZE-1:0] evict_byteen_stc;
    wire [(8 * WORD_SIZE)-1:0] read_word_stc = read_data_stc[stC.req.word_idx];
    wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_idx_std;
    if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_sector_idx_std
        assign sector_idx_std = stD.req.word_idx[$clog2((LINE_SIZE / WORD_SIZE))-1 -: $clog2((LINE_SIZE / SECTOR_SIZE))];
    end else begin : g_sector_idx_std0
        assign sector_idx_std = '0;
    end
    wire [(8 * LINE_SIZE)-1:0] fbuf_line = {(LINE_SIZE / SECTOR_SIZE){fbuf_data_r}};
    VX_cache_data #(
        .CACHE_SIZE   (CACHE_SIZE),
        .LINE_SIZE    (LINE_SIZE),
        .NUM_BANKS    (NUM_BANKS),
        .NUM_WAYS     (NUM_WAYS),
        .WORD_SIZE    (WORD_SIZE),
        .SECTOR_SIZE  (SECTOR_SIZE),
        .WRITE_ENABLE (WRITE_ENABLE),
        .WRITEBACK    (WRITEBACK),
        .DIRTY_BYTES  (DIRTY_BYTES)
    ) cache_data (
        .clk          (clk),
        .reset        (reset),
        .init         (do_init_std),
        .fill         (do_fill_std && ~stD.req.is_passthru_fill && ~pipe_stall),
        .flush        (do_flush_std && ~pipe_stall),
        .read         (do_read_std && ~pipe_stall),
        .write        (do_write_std && ~pipe_stall),
        .evict_way    (stD.req.way_idx),
        .tag_matches  (stD.tag_matches),
        .line_idx     (stD.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]),
        .fill_data    (fbuf_line),
        .write_word   (stD.wdata),
        .word_idx     (stD.req.word_idx),
        .sector_idx   (sector_idx_std),
        .way_idx_r    (stC.req.way_idx),
        .write_byteen (stD.req.byteen),
        .read_data    (read_data_stc),
        .evict_byteen (evict_byteen_stc)
    );
    wire [(8 * WORD_SIZE)-1:0] word_stc;
    if ((WRITE_ENABLE != 0) && (!WRITEBACK || (AMO_ENABLE != 0 && IS_LLC != 0))) begin : g_word_stc
        VX_pipe_register #(
            .DATAW ((8 * WORD_SIZE))
        ) reg_word_stc (
            .clk      (clk),
            .reset    (1'b0),
            .enable   (~pipe_stall),
            .data_in  (stD.wdata),
            .data_out (word_stc)
        );
    end else begin : g_no_word_stc
        assign word_stc = '0;
    end
    assign mshr_allocate_st0 = st0.req.valid && st0.req.is_creq && ~st0.req.is_replay;
    wire mshr_finalize_st1 = st1.req.valid && st1.req.is_creq && ~st1.req.is_replay;
    wire is_amo_fwd_rel = (AMO_ENABLE != 0) && (IS_LLC == 0)
                        && st1.req.amo.amo_valid && st1.req.valid
                        && st1.req.is_creq && ~st1.req.is_replay;
    wire mshr_release_st1;
    if (WRITEBACK) begin : g_mshr_release
        assign mshr_release_st1 = st1.lk.is_hit && ~is_amo_fwd_rel;
    end else begin : g_mshr_release_ro
        assign mshr_release_st1 = (st1.lk.is_hit || (st1.req.rw && ~st1.lk.mshr_pending)) && ~is_amo_fwd_rel;
    end
    wire mshr_release_fire = mshr_finalize_st1 && mshr_release_st1 && ~pipe_stall;
    wire [1:0] mshr_dequeue;
    VX_popcount #( 
        .N ($bits({(replay_fire || fwd_fire), mshr_release_fire})), 
        .MODEL (1) 
    ) __pop_count_ex0 ( 
        .data_in  ({(replay_fire || fwd_fire), mshr_release_fire}), 
        .data_out (mshr_dequeue) 
    );
    VX_pending_size #(
        .SIZE  (MSHR_SIZE),
        .DECRW (2)
    ) mshr_pending_size (
        .clk   (clk),
        .reset (reset),
        .incr  (core_req_fire),
        .decr  (mshr_dequeue),
        . empty (),
        . alm_empty (),
        .full  (mshr_alm_full),
        . alm_full (),
        . size ()
    );
    VX_cache_mshr #(
        .INSTANCE_ID (""),
        .BANK_ID     (BANK_ID),
        .LINE_SIZE   (LINE_SIZE),
        .SECTOR_SIZE (SECTOR_SIZE),
        .NUM_BANKS   (NUM_BANKS),
        .MSHR_SIZE   (MSHR_SIZE),
        .WRITEBACK   (WRITEBACK),
        .AMO_ENABLE  (AMO_ENABLE != 0),
        .AMO_PASSTHRU ((AMO_ENABLE != 0) && (IS_LLC == 0)),
        .WORD_SEL_WIDTH (WORD_SEL_WIDTH),
        .DATA_WIDTH  (WORD_SEL_WIDTH + WORD_SIZE + (8 * WORD_SIZE) + TAG_WIDTH + REQ_SEL_WIDTH + AMO_REQ_BITS)
    ) cache_mshr (
        .clk                 (clk),
        .reset               (reset),
        .deq_req_uuid        (req_uuid_sel),
        .alc_req_uuid        (req_uuid_st0),
        .fin_req_uuid        (req_uuid_st1),
        .fill_valid          (mem_rsp_fire),
        .fill_id             (mem_rsp_id),
        .fill_addr           (mem_rsp_addr),
        .fill_sector         (mem_rsp_sector),
        .probe_addr          (core_req_addr),
        .probe_pending_ld    (mshr_probe_pending_ld),
        .probe_pending_amo   (mshr_probe_pending_amo),
        .probe_any_ld        (mshr_any_ld),
        .probe_any_amo       (mshr_any_amo),
        .persist_ld          (mshr_persist_ld),
        .persist_amo         (mshr_persist_amo),
        .dequeue_valid       (replay_valid),
        .dequeue_addr        (replay_addr),
        .dequeue_rw          (replay_rw),
        .dequeue_data        ({replay_wsel, replay_byteen, replay_data, replay_tag, replay_idx, replay_amo}),
        .dequeue_id          (replay_id),
        .dequeue_ready       (replay_ready || fwd_fire),
        .allocate_valid      (mshr_allocate_st0 && ~pipe_stall),
        .allocate_addr       (st0.req.addr),
        .allocate_sector     (sector_idx_st0),
        .allocate_word_idx   (st0.req.word_idx),
        .allocate_rw         (st0.req.rw),
        .allocate_is_amo     (AMO_ENABLE ? st0.req.amo.amo_valid : 1'b0),
        .allocate_data       ({st0.req.word_idx, st0.req.byteen, write_word_st0, st0.req.tag, st0.req.req_idx, st0.req.amo}),
        .allocate_id         (mshr_alloc_id),
        .allocate_pending    (mshr_pending_raw),
        .allocate_pending_wr (mshr_pending_wr_raw),
        .allocate_pending_ovl (mshr_pending_ovl_raw),
        .allocate_previd     (mshr_previd),
        . allocate_ready (),
        .finalize_valid      (mshr_finalize_st1 && ~pipe_stall),
        .finalize_is_release (mshr_release_st1),
        .finalize_is_pending (st1.lk.mshr_pending && ~mshr_release_st1),
        .finalize_id         (st1.req.mshr_id),
        .finalize_previd     (st1.lk.mshr_previd),
        .empty               (mshr_valid_empty)
    );
    if (AMO_ENABLE) begin : g_amo
        wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] amo_res_addr_n;
        wire [WORD_SIZE-1:0]           amo_byteen_n;
        wire [WORD_SEL_WIDTH-1:0]      amo_word_idx_n;
        if (PIPE_EX == 0) begin : g_resn0
            assign amo_res_addr_n = st0.req.addr;
            assign amo_byteen_n   = st0.req.byteen;
            assign amo_word_idx_n = st0.req.word_idx;
        end else begin : g_resn
            VX_pipe_register #(
                .DATAW (((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS)) + WORD_SIZE + WORD_SEL_WIDTH),
                .DEPTH (PIPE_EX - 1)
            ) reg_resn (
                .clk      (clk),
                .reset    (reset),
                .enable   (~pipe_stall),
                .data_in  ({st1.req.addr, st1.req.byteen, st1.req.word_idx}),
                .data_out ({amo_res_addr_n, amo_byteen_n, amo_word_idx_n})
            );
        end
        VX_cache_amo #(
            .IS_LLC          (IS_LLC),
            .NUM_RES_ENTRIES (4),
            .LINE_ADDR_BITS  (((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))),
            .WORD_WIDTH      ((8 * WORD_SIZE)),
            .WORD_SIZE       (WORD_SIZE),
            .WORD_SEL_WIDTH  (WORD_SEL_WIDTH),
            .TAG_WIDTH       (TAG_WIDTH),
            .REQ_SEL_WIDTH   (REQ_SEL_WIDTH),
            .ATTR_WIDTH      ((((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)),
            .MSHR_SIZE       (MSHR_SIZE),
            .MSHR_ADDR_WIDTH (MSHR_ADDR_WIDTH),
            .WORDS_PER_LINE  ((LINE_SIZE / WORD_SIZE)),
            .WORDS_PER_SECTOR((SECTOR_SIZE / WORD_SIZE)),
            .PIPE_EX         (PIPE_EX)
        ) amo (
            .clk                    (clk),
            .reset                  (reset),
            .pipe_stall             (pipe_stall),
            .amo_st0                (st0.req.amo),
            .valid_st0              (st0.req.valid),
            .is_creq_st0            (st0.req.is_creq),
            .is_hit_st0             ((| tag_matches_st0)),
            .is_replay_st0          (st0.req.is_replay),
            .amo_st1                (stC.req.amo),
            .valid_st1              (stC.req.valid),
            .is_creq_st1            (stC.req.is_creq),
            .is_hit_st1             (stC.lk.is_hit),
            .is_replay_st1          (stC.req.is_replay),
            .do_write_st1           (do_write_stc),
            .read_word_st1          (read_word_stc),
            .read_word_fwd_st1      (read_word_fwd_stc),
            .byteen_st1             (stC.req.byteen),
            .write_word_st1         (word_stc),
            .word_idx_st0           (st0.req.word_idx),
            .word_idx_st1           (stC.req.word_idx),
            .addr_st1               (addr_stc),
            .res_addr_n             (amo_res_addr_n),
            .byteen_n               (amo_byteen_n),
            .word_idx_n             (amo_word_idx_n),
            .tag_st1                (stC.req.tag),
            .req_idx_st1            (stC.req.req_idx),
            .attr_st1               (stC.req.attr),
            .wb_fire                (amo_wb_fire),
            .mshr_allocate_st0      (mshr_allocate_st0),
            .mshr_alloc_id_st0      (mshr_alloc_id),
            .mshr_id_st1            (stC.req.mshr_id),
            .mem_rsp_fire           (mem_rsp_fire),
            .mem_rsp_id             (mem_rsp_id),
            .mem_rsp_data           (mem_rsp_data),
            .is_fill_sel            (fill_enable),
            .core_req_valid         (core_req_valid),
            .core_req_is_amo        (core_req_amo.amo_valid),
            .core_req_rw            (core_req_rw),
            .core_req_fire          (core_req_fire),
            .rw_st0                 (st0.req.rw),
            .mshr_probe_pending_ld  (mshr_probe_pending_ld),
            .mshr_probe_pending_amo (mshr_probe_pending_amo),
            .mshr_any_ld            (mshr_any_ld),
            .mshr_any_amo           (mshr_any_amo),
            .mshr_persist_ld        (mshr_persist_ld),
            .mshr_persist_amo       (mshr_persist_amo),
            .amo_hit_st1            (amo_hit_st1),
            .commit_busy            (amo_commit_busy),
            .chain_stall            (amo_chain_stall),
            .wb_pending             (amo_wb_pending),
            .wbq_full               (amo_wbq_full),
            .rsp_data               (amo_rsp_data),
            .rd_fwd_mask            (amo_rd_fwd_mask),
            .rd_fwd_data            (amo_rd_fwd_data),
            .wb_addr                (amo_wb_addr),
            .wb_word_idx            (amo_wb_word_idx),
            .wb_byteen              (amo_wb_byteen),
            .wb_data                (amo_wb_data),
            .wb_tag                 (amo_wb_tag),
            .wb_idx                 (amo_wb_idx),
            .wb_attr                (amo_wb_attr),
            .is_amo_fwd_st0         (is_amo_fwd_st0),
            .is_amo_fwd_st1         (is_amo_fwd_st1),
            .is_amo_replay_st1      (is_amo_replay_st1),
            .is_passthru_fill_sel   (is_passthru_fill_sel),
            .amo_ptw_word_st1       (amo_ptw_word_st1),
            .req_input_defer        (req_input_defer)
        );
    end else begin : g_no_amo
        assign {amo_hit_st1, amo_commit_busy, amo_wb_pending, amo_chain_stall, amo_wbq_full} = '0;
        assign {amo_rd_fwd_mask, amo_rd_fwd_data} = '0;
        assign {amo_rsp_data, amo_wb_addr, amo_wb_word_idx, amo_wb_byteen} = '0;
        assign {amo_wb_data, amo_wb_tag, amo_wb_idx, amo_wb_attr} = '0;
        assign {is_amo_fwd_st0, is_amo_fwd_st1, is_amo_replay_st1} = '0;
        assign {is_passthru_fill_sel, amo_ptw_word_st1, req_input_defer} = '0;
    end
    wire crsp_queue_valid = do_read_stc && eff_hit_stc && ~is_amo_fwd_st1 && ~amo_chain_stall;
    wire crsp_queue_ready;
    if (AMO_ENABLE && IS_LLC) begin : g_read_word_fwd
        for (genvar b = 0; b < WORD_SIZE; ++b) begin : g_b
            assign read_word_fwd_stc[b*8 +: 8] = amo_rd_fwd_mask[b] ? amo_rd_fwd_data[b*8 +: 8]
                                                                    : read_word_stc[b*8 +: 8];
        end
    end else begin : g_read_word_raw
        assign read_word_fwd_stc = read_word_stc;
    end
    wire [(8 * WORD_SIZE)-1:0] crsp_queue_data = is_amo_replay_st1 ? amo_ptw_word_st1
                                              : (amo_hit_st1 ? amo_rsp_data : read_word_fwd_stc);
    reg fwd_active_r;
    wire fwd_stage = mem_rsp_fire && ~is_passthru_fill_sel;
    wire fwd_close = replay_valid && fwd_active_r
                  && (replay_rw || replay_amo.amo_valid);
    assign fwd_head    = fwd_active_r && replay_valid
                      && ~replay_rw && ~replay_amo.amo_valid
                      && ~crsp_queue_valid && ~pipe_stall;
    assign fwd_pending = fwd_active_r && replay_valid;
    assign fwd_fire    = fwd_head && crsp_queue_ready;
    always @(posedge clk) begin
        if (reset) begin
            fwd_active_r <= 1'b0;
        end else begin
            if (fwd_stage) begin
                fwd_active_r <= 1'b1;
            end else if (fwd_close) begin
                fwd_active_r <= 1'b0;
            end
        end
        if (fwd_stage) begin
            fbuf_data_r <= mem_rsp_data;
            fbuf_addr_r <= mem_rsp_addr;
        end
    end
    if ((SECTOR_SIZE / WORD_SIZE) > 1) begin : g_fwd_word
        wire [$clog2((SECTOR_SIZE / WORD_SIZE))-1:0] fwd_wsel = replay_wsel[$clog2((SECTOR_SIZE / WORD_SIZE))-1:0];
        assign fwd_word = fbuf_data_r[fwd_wsel * (8 * WORD_SIZE) +: (8 * WORD_SIZE)];
    end else begin : g_fwd_word_1
        assign fwd_word = fbuf_data_r[(8 * WORD_SIZE)-1:0];
    end
    VX_elastic_buffer #(
        .DATAW   (TAG_WIDTH + (8 * WORD_SIZE) + REQ_SEL_WIDTH),
        .SIZE    (CRSQ_QUEUE_SIZE),
        .OUT_REG ((((CORE_OUT_BUF & 7) < 2) ? (CORE_OUT_BUF & 7) : ((CORE_OUT_BUF & 7) - 2)))
    ) core_rsp_queue (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (crsp_queue_valid || fwd_head),
        .ready_in  (crsp_queue_ready),
        .data_in   (crsp_queue_valid ? {stC.req.tag, crsp_queue_data, stC.req.req_idx}
                                     : {replay_tag, fwd_word, replay_idx}),
        .data_out  ({core_rsp_tag, core_rsp_data, core_rsp_idx}),
        .valid_out (core_rsp_valid),
        .ready_out (core_rsp_ready)
    );
    assign crsp_queue_stall = crsp_queue_valid && ~crsp_queue_ready;
    localparam SEC = (LINE_SIZE / SECTOR_SIZE);
    wire mreq_queue_push, mreq_queue_pop;
    wire [(8 * SECTOR_SIZE)-1:0] mreq_queue_data;
    wire [SECTOR_SIZE-1:0] mreq_queue_byteen;
    wire [((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1:0] mreq_queue_addr;
    wire [MEM_TAG_WIDTH-1:0] mreq_queue_tag;
    wire mreq_queue_rw;
    wire is_fill_or_flush_stc = stC.req.is_fill || (stC.req.is_flush && WRITEBACK);
    wire do_fill_or_flush_stc = stC.req.valid && is_fill_or_flush_stc;
    wire do_writeback_stc = do_fill_or_flush_stc && stC.lk.is_dirty && ~stC.lk.is_refill;
    wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] evict_addr_stc = {stC.lk.evict_tag, stC.req.addr[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]};
    wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_idx_stc;
    if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_sector_idx_stc
        assign sector_idx_stc = stC.req.word_idx[$clog2((LINE_SIZE / WORD_SIZE))-1 -: $clog2((LINE_SIZE / SECTOR_SIZE))];
    end else begin : g_sector_idx_stc0
        assign sector_idx_stc = '0;
    end
    reg [SEC-1:0] wb_mask_r;
    reg wb_done_r;
    wire wb_active = (| wb_mask_r);
    wire [SEC-1:0] wb_mask_cur = wb_active ? wb_mask_r
                               : ((do_writeback_stc && ~wb_done_r) ? stC.lk.evict_dirty_mask : {SEC{1'b0}});
    wire is_wb_beat = (| wb_mask_cur);
    wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] wb_sector;
    VX_priority_encoder #(
        .N (SEC)
    ) wb_sector_sel (
        .data_in   (wb_mask_cur),
        .index_out (wb_sector),
        . valid_out (),
        . onehot_out ()
    );
    wire [SEC-1:0] wb_sec_oh = SEC'(1) << wb_sector;
    wire wb_beat_accept = is_wb_beat && ~mreq_queue_alm_full;
    wire [SEC-1:0] wb_mask_nxt = wb_beat_accept ? (wb_mask_cur & ~wb_sec_oh) : wb_mask_cur;
    assign wb_hold = (| wb_mask_nxt);  
    always @(posedge clk) begin
        if (reset) begin
            wb_mask_r <= '0;
            wb_done_r <= 1'b0;
        end else begin
            wb_mask_r <= wb_mask_nxt;
            if (is_wb_beat && ~wb_hold) begin
                wb_done_r <= 1'b1;
            end
            if (~pipe_stall) begin
                wb_done_r <= 1'b0;
            end
        end
    end
    wire [((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1:0] wb_mreq_addr, rd_mreq_addr;
    if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_sec_addr
        assign wb_mreq_addr = {evict_addr_stc, wb_sector};
        assign rd_mreq_addr = {addr_stc, sector_idx_stc};
    end else begin : g_no_sec_addr
        assign wb_mreq_addr = evict_addr_stc;
        assign rd_mreq_addr = addr_stc;
    end
    wire [(8 * LINE_SIZE)-1:0]   read_data_flat_stc = read_data_stc;
    wire [(8 * SECTOR_SIZE)-1:0] wb_data_sec = read_data_flat_stc[wb_sector*(8 * SECTOR_SIZE) +: (8 * SECTOR_SIZE)];
    wire [SECTOR_SIZE-1:0]      wb_byteen_sec = evict_byteen_stc[wb_sector*SECTOR_SIZE +: SECTOR_SIZE];
    if (WRITE_ENABLE) begin : g_mreq_queue
        if (WRITEBACK) begin : g_wb
            if (DIRTY_BYTES) begin : g_dirty_bytes
                wire has_dirty_bytes = (| evict_byteen_stc);
            end
            wire fill_req_push = (do_read_stc || do_write_stc) && ~stC.lk.is_hit && ~stC.lk.mshr_pending && ~pipe_stall;
            assign mreq_queue_push   = fill_req_push || wb_beat_accept;
            assign mreq_queue_addr   = is_wb_beat ? wb_mreq_addr : rd_mreq_addr;
            assign mreq_queue_rw     = is_wb_beat;
            assign mreq_queue_data   = wb_data_sec;  
            assign mreq_queue_byteen = is_wb_beat ? wb_byteen_sec : {SECTOR_SIZE{1'b1}};
        end else begin : g_wt
            wire [LINE_SIZE-1:0] full_byteen;
            VX_demux #(
                .DATAW (WORD_SIZE),
                .N     ((LINE_SIZE / WORD_SIZE))
            ) byteen_demux (
                .sel_in   (stC.req.word_idx),
                .data_in  (stC.req.byteen),
                .data_out (full_byteen)
            );
            wire [SECTOR_SIZE-1:0] sec_byteen = full_byteen[sector_idx_stc*SECTOR_SIZE +: SECTOR_SIZE];
            assign mreq_queue_push = ((do_read_stc && ~eff_hit_stc && ~stC.lk.mshr_pending)
                                  || (do_write_stc && ~stC.req.is_replay)
                                  || is_amo_fwd_st1) && ~pipe_stall;
            assign mreq_queue_addr = rd_mreq_addr;
            assign mreq_queue_rw = stC.req.rw;
            assign mreq_queue_data = {(SECTOR_SIZE / WORD_SIZE){word_stc}};
            assign mreq_queue_byteen = (stC.req.rw || is_amo_fwd_st1) ? sec_byteen : {SECTOR_SIZE{1'b1}};
        end
    end else begin : g_mreq_queue_ro
        assign mreq_queue_push = (do_read_stc && ~stC.lk.is_hit && ~stC.lk.mshr_pending) && ~pipe_stall;
        assign mreq_queue_addr = rd_mreq_addr;
        assign mreq_queue_rw = 0;
        assign mreq_queue_data = '0;
        assign mreq_queue_byteen = {SECTOR_SIZE{1'b1}};
    end
    if (UUID_WIDTH != 0) begin : g_mreq_queue_tag_uuid
        assign mreq_queue_tag = {req_uuid_stc, stC.req.mshr_id};
    end else begin : g_mreq_queue_tag
        assign mreq_queue_tag = stC.req.mshr_id;
    end
    assign mreq_queue_pop = mem_req_valid && mem_req_ready;
    VX_fifo_queue #(
        .DATAW    (1 + ((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS)) + SECTOR_SIZE + (8 * SECTOR_SIZE) + MEM_TAG_WIDTH + (((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)),
        .DEPTH    (MREQ_QUEUE_SIZE),
        .ALM_FULL (MREQ_QUEUE_SIZE - PIPELINE_STAGES),
        .OUT_REG  ((((MEM_OUT_BUF & 7) < 2) ? (MEM_OUT_BUF & 7) : ((MEM_OUT_BUF & 7) - 2)))
    ) mem_req_queue (
        .clk      (clk),
        .reset    (reset),
        .push     (mreq_queue_push),
        .pop      (mreq_queue_pop),
        .data_in  ({mreq_queue_rw, mreq_queue_addr, mreq_queue_byteen, mreq_queue_data, mreq_queue_tag, stC.req.attr}),
        .data_out ({mem_req_rw, mem_req_addr, mem_req_byteen, mem_req_data, mem_req_tag, mem_req_attr}),
        .empty    (mreq_queue_empty),
        .alm_full (mreq_queue_alm_full),
        . full (),
        . alm_empty (),
        . size ()
    );
    assign mem_req_valid = ~mreq_queue_empty;
endmodule
