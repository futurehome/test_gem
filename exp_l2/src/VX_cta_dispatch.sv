module VX_cta_dispatch import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire                      clk,
    input wire                      reset,
    VX_kmu_bus_if             kmu_bus_if,
    input wire [4-1:0] active_warps,
    input wire                      warp_done,
    input wire [NW_WIDTH-1:0]       warp_done_wid,
    output wire                     cta_fire,
    output wire [NW_WIDTH-1:0]      cta_wid,
    output wire [PC_BITS-1:0]       cta_PC,
    output wire [4-1:0] cta_tmask,
    output wire [32-1:0] cta_param,
    output wire                     cta_init,
    input wire [NW_WIDTH-1:0]       csr_rd_wid,
    input wire [NCTA_WIDTH-1:0]     csr_rd_cta_id,
    output cta_csrs_t               cta_rd_csrs,
    output cta_lane_t [4-1:0] cta_rd_lane,
    input wire [NW_WIDTH-1:0]       schedule_wid,
    output wire [NCTA_WIDTH-1:0]    schedule_cta_id,
    output wire                     busy
);
    localparam NUM_CTA_SLOTS= 4;
    localparam CS_BITS      = NW_WIDTH;  
    localparam LMEM_SIZE    = (1 << 14);
    wire                    rem_warps_read;
    wire                    rem_warps_write;
    wire [CS_BITS-1:0]      rem_warps_waddr;
    wire [NW_WIDTH:0]       rem_warps_wdata;
    wire [CS_BITS-1:0]      rem_warps_raddr;
    wire [NW_WIDTH:0]       rem_warps_rdata;
    VX_dp_ram #(
        .DATAW (NW_WIDTH+1),
        .SIZE  (NUM_CTA_SLOTS),
        .RDW_MODE ("R"),
        .OUT_REG (1)
    ) rem_warps_ram (
        .clk   (clk),
        .reset (reset),
        .wren  (1'b1),
        .read  (rem_warps_read),
        .write (rem_warps_write),
        .waddr (rem_warps_waddr),
        .wdata (rem_warps_wdata),
        .raddr (rem_warps_raddr),
        .rdata (rem_warps_rdata)
    );
    reg [NUM_CTA_SLOTS-1:0] slot_valid_r;           
    reg [CS_BITS-1:0]       tail_r;                 
    reg [14-1:0] cur_lmem_base_r;
    reg [4-1:0][CS_BITS-1:0] cta_slot_per_warp_r;
    wire [CS_BITS-1:0] done_slot = cta_slot_per_warp_r[warp_done_wid];
    reg                 warp_done_r;
    reg                 warp_done_r_dly;
    reg [CS_BITS-1:0]   done_slot_r;
    reg [CS_BITS-1:0]   done_slot_r_dly;
    reg [7:0]           cur_ctx_id_r;
    reg [4-1:0][4-1:0] warp_init_lanes_r;
    reg                 warp_skip_init_r;
    typedef enum logic { IDLE = 0, DISPATCH = 1 } state_t;
    state_t state;
    reg [PC_BITS-1:0]               warp_PC;
    reg [PC_BITS-1:0]               entry_r;
    reg [2:0][31:0]                 block_idx_r;
    reg [2:0][CTA_TID_WIDTH:0]      block_dim_r;
    reg [2:0][31:0]                 grid_dim_r;
    reg [32-1:0] param_r;
    reg [CTA_TID_WIDTH:0]           block_size_r;
    reg [2:0][CTA_TID_WIDTH-1:0]    warp_step_r;
    reg [NW_WIDTH:0]                cluster_size_r;
    reg                             warp_fire_r;
    reg [NW_WIDTH-1:0]              warp_id_r;
    reg [4-1:0]   warp_tmask_r;
    reg [NW_WIDTH-1:0]              cta_rank_r;
    reg [2:0][CTA_TID_WIDTH-1:0]    thread_idx_r;
    reg [CS_BITS-1:0]               cur_slot_r;
    reg  [4-1:0] dispatched_warps;
    wire [NW_WIDTH-1:0] warp_id_n;
    wire                warp_ready;
    VX_priority_encoder #(
        .N       (4),
        .REVERSE (0)
    ) priority_enc (
        .data_in   (~(active_warps | dispatched_warps)),
        . onehot_out (),
        .index_out (warp_id_n),
        .valid_out (warp_ready)
    );
    wire kmu_bus_if_fire = kmu_bus_if.valid && kmu_bus_if.ready;
    kmu_req_t kmu_req;
    assign kmu_req = kmu_req_t'(kmu_bus_if.data);
    wire kmu_is_frag = (kmu_req.kind == KMU_KIND_FRAGMENT);
    wire [2:0][31:0] kmu_grid_dim  = kmu_is_frag ? {3{32'd1}} : kmu_req.args.compute.grid_dim;
    wire [2:0][31:0] kmu_block_idx = kmu_is_frag ? '0         : kmu_req.args.compute.block_idx;
    wire [CTA_TID_WIDTH:0] eff_block_size   = kmu_req.args.compute.block_size;
    wire [NW_WIDTH:0]      eff_cluster_size = kmu_req.args.compute.cluster_size;
    wire                   eff_is_first     = kmu_req.args.compute.is_first_of_cluster;
    wire frag_inflight;
    wire is_frag_warp;
    wire [4-1:0][FRAG_LANE_BITS-1:0] frag_stamps_sel;
    wire [NW_WIDTH:0]      cta_num_warps;
    wire [NW_WIDTH:0]      kmu_num_warps;
    wire [CTA_TID_WIDTH:0] block_size_next;
    wire [CTA_TID_WIDTH:0] block_size_cur;
    wire [4-1:0] partial_tmask;
    assign block_size_cur = warp_fire_r ? block_size_next : block_size_r;
    if (NT_BITS > 0) begin : g_nt_nonzero
        assign cta_num_warps = (NW_WIDTH+1)'(block_size_r[CTA_TID_WIDTH:NT_BITS]) + (NW_WIDTH+1)'(|block_size_r[NT_BITS-1:0]);
        assign kmu_num_warps = (NW_WIDTH+1)'(eff_block_size[CTA_TID_WIDTH:NT_BITS]) + (NW_WIDTH+1)'(|eff_block_size[NT_BITS-1:0]);
        assign block_size_next = {block_size_r[CTA_TID_WIDTH:NT_BITS] - 1'b1, block_size_r[NT_BITS-1:0]};
        assign partial_tmask = (4'(1) << block_size_cur[NT_BITS-1:0]) - 4'(1);
    end else begin : g_nt_zero
        assign cta_num_warps = (NW_WIDTH+1)'(block_size_r);
        assign kmu_num_warps = (NW_WIDTH+1)'(eff_block_size);
        assign block_size_next = (CTA_TID_WIDTH+1)'(block_size_r - 1'b1);
        assign partial_tmask = 4'(0);
    end
    wire is_full_warp = |block_size_cur[CTA_TID_WIDTH:NT_BITS];
    wire [4-1:0] launch_tmask =
        is_full_warp ? {4{1'b1}} : partial_tmask;
    wire [4-1:0] slot_needs_init;
    for (genvar w = 0; w < 4; ++w) begin : g_needs_init
        assign slot_needs_init[w] = |(launch_tmask & ~warp_init_lanes_r[w]);
    end
    wire is_last_warp = (cta_num_warps == (NW_WIDTH+1)'(1));
    wire [CTA_TID_WIDTH:0] next_x = {1'b0, thread_idx_r[0]} + {1'b0, warp_step_r[0]};
    wire                   wrap_x = (next_x >= block_dim_r[0]);
    wire [CTA_TID_WIDTH:0] next_y = ({1'b0, thread_idx_r[1]} + {1'b0, warp_step_r[1]}) + (CTA_TID_WIDTH+1)'(wrap_x);
    wire                   wrap_y = (next_y >= block_dim_r[1]);
    reg rem_warps_write_r;
    reg [CS_BITS-1:0] rem_warps_waddr_r;
    reg [NW_WIDTH:0]  rem_warps_wdata_r;
    reg rem_warps_write_rr;
    reg [CS_BITS-1:0] rem_warps_waddr_rr;
    reg [NW_WIDTH:0]  rem_warps_wdata_rr;
    wire [NW_WIDTH:0] rem_warps_rdata_fwd =
        (rem_warps_write_r  && (rem_warps_waddr_r  == done_slot_r_dly)) ? rem_warps_wdata_r  :
        (rem_warps_write_rr && (rem_warps_waddr_rr == done_slot_r_dly)) ? rem_warps_wdata_rr :
        rem_warps_rdata;
    wire cta_done = warp_done_r_dly
                 && slot_valid_r[done_slot_r_dly]
                 && (rem_warps_rdata_fwd == (NW_WIDTH+1)'(1));
    localparam LMEM_LOG = 14;
    wire [LMEM_LOG:0] stride = kmu_req.aligned_lmem_size;
    wire is_first_of_cluster = eff_is_first;
    reg [NW_WIDTH:0] usable_slots_r;
    wire [NW_WIDTH:0] cluster_k_raw = eff_cluster_size;
    wire [NW_WIDTH:0] cluster_k = (cluster_k_raw > usable_slots_r) ? usable_slots_r
                                : (cluster_k_raw == 0) ? (NW_WIDTH+1)'(1) : cluster_k_raw;
    localparam PROD_W = LMEM_LOG + NW_WIDTH + 2;
    always_ff @(posedge clk) begin
        if (reset) begin
            usable_slots_r <= (NW_WIDTH+1)'(NUM_CTA_SLOTS);
        end else begin
            if (stride == 0) begin
                usable_slots_r <= (NW_WIDTH+1)'(NUM_CTA_SLOTS);
            end else begin
                usable_slots_r <= (NW_WIDTH+1)'(1);
                for (integer m = 1; m <= NUM_CTA_SLOTS; m = m + 1) begin
                    if (PROD_W'(m) * PROD_W'(stride) <= PROD_W'(LMEM_SIZE)) begin
                        usable_slots_r <= (NW_WIDTH+1)'(m);
                    end
                end
            end
        end
    end
    wire [NW_WIDTH+1:0] tail_ext = {2'b0, tail_r};
    wire [NW_WIDTH+1:0] usable_ext = {1'b0, usable_slots_r};
    wire [CS_BITS-1:0] base_tail = (tail_ext >= usable_ext) ? CS_BITS'(0) : tail_r;
    wire cluster_prewrap = is_first_of_cluster
        && (({2'b0, base_tail} + {1'b0, cluster_k}) > usable_ext);
    wire [CS_BITS-1:0] base_slot = cluster_prewrap ? CS_BITS'(0) : base_tail;
    wire [NW_WIDTH+1:0] next_tail_raw = {2'b0, base_slot} + (NW_WIDTH+2)'(1);
    wire [CS_BITS-1:0] next_tail = (next_tail_raw >= usable_ext)
                                 ? CS_BITS'(0) : next_tail_raw[CS_BITS-1:0];
    wire [LMEM_LOG-1:0] base_lmem = (LMEM_LOG)'((LMEM_LOG+NW_WIDTH+1)'(base_slot) * (LMEM_LOG+NW_WIDTH+1)'(stride));
    wire [NUM_CTA_SLOTS-1:0] window_ones = (NUM_CTA_SLOTS'(1) << cluster_k) - NUM_CTA_SLOTS'(1);
    wire [NUM_CTA_SLOTS-1:0] cluster_window = window_ones << base_slot;
    wire cluster_window_free = ((slot_valid_r & cluster_window) == '0);
    wire admit_ok = is_first_of_cluster ? cluster_window_free : ~slot_valid_r[base_slot];
    assign kmu_bus_if.ready = (state == IDLE) && admit_ok && !rem_warps_write_r
                           && !frag_inflight;
    assign rem_warps_read  = warp_done_r;
    assign rem_warps_raddr = done_slot_r;
    assign rem_warps_write = (kmu_bus_if_fire && state == IDLE) || rem_warps_write_r;
    assign rem_warps_waddr = (kmu_bus_if_fire && state == IDLE) ? base_slot : rem_warps_waddr_r;
    assign rem_warps_wdata = (kmu_bus_if_fire && state == IDLE) ? (NW_WIDTH+1)'(kmu_num_warps) : rem_warps_wdata_r;
    always_ff @(posedge clk) begin
        if (reset) begin
            state           <= IDLE;
            warp_fire_r     <= 0;
            warp_id_r       <= '0;
            warp_tmask_r    <= '0;
            cur_ctx_id_r    <= '0;
            warp_init_lanes_r <= '0;
            warp_skip_init_r <= 0;
            tail_r          <= '0;
            cur_lmem_base_r <= '0;
            slot_valid_r    <= '0;
            dispatched_warps<= '0;
            warp_done_r     <= 0;
            warp_done_r_dly <= 0;
            done_slot_r     <= '0;
            done_slot_r_dly <= '0;
            cur_slot_r      <= '0;
            cluster_size_r <= (NW_WIDTH+1)'(1);   
            rem_warps_waddr_r <= '0;
            rem_warps_wdata_r <= '0;
            rem_warps_write_r <= 0;
            rem_warps_waddr_rr <= '0;
            rem_warps_wdata_rr <= '0;
            rem_warps_write_rr <= 0;
            cta_slot_per_warp_r <= '0;
        end else begin
            warp_done_r     <= warp_done;
            warp_done_r_dly <= warp_done_r;
            if (warp_done) done_slot_r <= done_slot;
            done_slot_r_dly <= done_slot_r;
            if ((state == DISPATCH) && warp_ready) begin
                cta_slot_per_warp_r[warp_id_n] <= cur_slot_r;
            end
            rem_warps_write_rr <= rem_warps_write_r;
            rem_warps_waddr_rr <= rem_warps_waddr_r;
            rem_warps_wdata_rr <= rem_warps_wdata_r;
            if (warp_done_r_dly && slot_valid_r[done_slot_r_dly]) begin
                rem_warps_waddr_r <= done_slot_r_dly;
                rem_warps_wdata_r <= rem_warps_rdata_fwd - 1;
                rem_warps_write_r <= 1;
                if (cta_done) begin
                    slot_valid_r[done_slot_r_dly] <= 1'b0;
                end
            end else begin
                rem_warps_write_r <= 0;
            end
            case (state)
                IDLE: begin
                    if (kmu_bus_if_fire) begin
                        if (kmu_req.ctx_id != cur_ctx_id_r) begin
                            cur_ctx_id_r <= kmu_req.ctx_id;
                            warp_init_lanes_r <= '0;
                        end
                        warp_PC      <= kmu_req.PC;
                        entry_r      <= kmu_req.entry;
                        block_idx_r  <= kmu_block_idx;
                        block_dim_r  <= kmu_req.args.compute.block_dim;
                        grid_dim_r   <= kmu_grid_dim;
                        param_r      <= kmu_req.param;
                        block_size_r <= eff_block_size;
                        warp_step_r  <= kmu_req.args.compute.warp_step;
                        cluster_size_r <= eff_cluster_size;
                        cta_rank_r   <= '0;
                        thread_idx_r <= '0;
                        cur_lmem_base_r <= base_lmem;
                        slot_valid_r[base_slot] <= 1'b1;
                        tail_r     <= (4 > 1) ? next_tail : CS_BITS'(0);
                        cur_slot_r <= base_slot;
                        dispatched_warps <= '0;
                        state <= DISPATCH;
                    end
                end
                DISPATCH: begin
                    if (warp_ready) begin
                        warp_fire_r  <= 1;
                        warp_id_r    <= warp_id_n;
                        dispatched_warps[warp_id_n] <= 1'b1;
                        warp_tmask_r <= launch_tmask;
                        warp_skip_init_r <= ~slot_needs_init[warp_id_n];
                    end else begin
                        warp_fire_r <= 0;
                    end
                    if (warp_fire_r) begin
                        cta_rank_r <= cta_rank_r + NW_WIDTH'(1);
                        block_size_r <= block_size_next;
                        warp_init_lanes_r[warp_id_r] <= warp_init_lanes_r[warp_id_r] | warp_tmask_r;
                        thread_idx_r[0] <= wrap_x ? CTA_TID_WIDTH'(next_x - block_dim_r[0]) : CTA_TID_WIDTH'(next_x);
                        thread_idx_r[1] <= wrap_y ? CTA_TID_WIDTH'(next_y - block_dim_r[1]) : CTA_TID_WIDTH'(next_y);
                        thread_idx_r[2] <= thread_idx_r[2] + warp_step_r[2] + CTA_TID_WIDTH'(wrap_y);
                        if (is_last_warp) begin
                            warp_fire_r <= 0;
                            state       <= IDLE;
                        end
                    end
                end
                default:;
            endcase
        end
    end
    cta_csrs_t cta_csrs;
    assign cta_fire  = warp_fire_r;
    assign cta_wid   = warp_id_r;
    assign cta_PC    = warp_PC;
    assign cta_tmask = warp_tmask_r;
    assign cta_param = cta_csrs.param;
    assign cta_init  = ~warp_skip_init_r;
    reg [NW_WIDTH:0] cta_size_r;
    always @(posedge clk) begin
        if (reset) begin
            cta_size_r <= '0;
        end else if (kmu_bus_if_fire) begin
            cta_size_r <= (NW_WIDTH+1)'(kmu_num_warps);
        end
    end
    assign cta_csrs.cta_id     = cur_slot_r;
    assign cta_csrs.cta_rank   = cta_rank_r;
    assign cta_csrs.cta_size   = cta_size_r;
    assign cta_csrs.block_idx  = block_idx_r;
    assign cta_csrs.block_dim  = block_dim_r;
    assign cta_csrs.grid_dim   = grid_dim_r;
    assign cta_csrs.entry      = entry_r;
    assign cta_csrs.param      = param_r;
    assign cta_csrs.lmem_addr  = 32'(32'hFFFF0000)
                               | 32'(cur_lmem_base_r);
    assign cta_csrs.cluster_size = 32'(cluster_size_r);
    assign busy = (state == DISPATCH) || kmu_bus_if_fire;
    wire                  cta_ctx_write;
    wire [NCTA_WIDTH-1:0] cta_ctx_waddr;
    cta_ctx_t             cta_ctx_wdata;
    wire [NCTA_WIDTH-1:0] cta_ctx_raddr;
    cta_ctx_t             cta_ctx_rdata;
    VX_dp_ram #(
        .DATAW     ($bits(cta_ctx_t)),
        .SIZE      (NUM_CTA_MAX),
        .RDW_MODE  ("R"),
        .OUT_REG   (1)
    ) cta_ctx_ram (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (cta_ctx_write),
        .wren  (1'b1),
        .waddr (cta_ctx_waddr),
        .wdata (cta_ctx_wdata),
        .raddr (cta_ctx_raddr),
        .rdata (cta_ctx_rdata)
    );
    wire                cta_warp_write;
    wire [NW_WIDTH-1:0] cta_warp_waddr;
    cta_warp_t          cta_warp_wdata;
    wire [NW_WIDTH-1:0] cta_warp_raddr;
    cta_warp_t          cta_warp_rdata;
    VX_dp_ram #(
        .DATAW     ($bits(cta_warp_t)),
        .SIZE      (4),
        .RDW_MODE  ("R"),
        .OUT_REG   (1)
    ) cta_warp_ram (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (cta_warp_write),
        .wren  (1'b1),
        .waddr (cta_warp_waddr),
        .wdata (cta_warp_wdata),
        .raddr (cta_warp_raddr),
        .rdata (cta_warp_rdata)
    );
    wire [2:0][CTA_TID_WIDTH-1:0] cta_base_tid = thread_idx_r;
    localparam TID_STEP   = 2;
    localparam TID_STAGES = (4 - 1 + TID_STEP - 1) / TID_STEP;
    function automatic logic [2:0][CTA_TID_WIDTH-1:0] tid_next (
        input logic [2:0][CTA_TID_WIDTH-1:0] prev,
        input logic [CTA_TID_WIDTH:0]        bd_x,
        input logic [CTA_TID_WIDTH:0]        bd_y
    );
        logic [CTA_TID_WIDTH:0] nx, ny;
        logic wx, wy;
        nx = {1'b0, prev[0]} + (CTA_TID_WIDTH+1)'(1);
        wx = (nx >= bd_x);
        ny = {1'b0, prev[1]} + (CTA_TID_WIDTH+1)'(wx);
        wy = wx && (ny >= bd_y);
        tid_next[0] = wx ? CTA_TID_WIDTH'(nx - bd_x) : CTA_TID_WIDTH'(nx);
        tid_next[1] = wy ? CTA_TID_WIDTH'(ny - bd_y) : CTA_TID_WIDTH'(ny);
        tid_next[2] = prev[2] + CTA_TID_WIDTH'(wy);
    endfunction
    typedef logic [4-1:0][2:0][CTA_TID_WIDTH-1:0] cta_tid_arr_t;
    cta_tid_arr_t                          tidp_tid [TID_STAGES+1];
    wire [TID_STAGES:0]                    tidp_valid;
    wire [TID_STAGES:0][NW_WIDTH-1:0]      tidp_wid;
    wire [TID_STAGES:0][NW_WIDTH-1:0]      tidp_rank;
    wire [TID_STAGES:0][CTA_TID_WIDTH:0] tidp_bdx;
    wire [TID_STAGES:0][CTA_TID_WIDTH:0] tidp_bdy;
    cta_tid_arr_t tidp_tid0;
    always @(*) begin
        tidp_tid0 = '0;
        tidp_tid0[0] = cta_base_tid;
    end
    assign tidp_tid[0]   = tidp_tid0;
    assign tidp_valid[0] = cta_fire;
    assign tidp_wid[0]   = cta_wid;
    assign tidp_rank[0]  = cta_csrs.cta_rank;
    assign tidp_bdx[0]   = cta_csrs.block_dim[0];
    assign tidp_bdy[0]   = cta_csrs.block_dim[1];
    for (genvar s = 1; s <= TID_STAGES; ++s) begin : g_tid_pipe
        cta_tid_arr_t nxt;
        always @(*) begin
            nxt = tidp_tid[s-1];
            for (integer k = 0; k < TID_STEP; k = k + 1) begin
                if (((s-1)*TID_STEP + k + 1) < 4) begin
                    nxt[(s-1)*TID_STEP + k + 1] = tid_next(nxt[(s-1)*TID_STEP + k], tidp_bdx[s-1], tidp_bdy[s-1]);
                end
            end
        end
        reg                    v_r;
        reg [NW_WIDTH-1:0]     wid_r, rank_r;
        reg [CTA_TID_WIDTH:0]  bdx_r, bdy_r;
        cta_tid_arr_t          tid_r;
        always @(posedge clk) begin
            if (reset) begin
                v_r <= 1'b0;
            end else begin
                v_r <= tidp_valid[s-1];
            end
            tid_r  <= nxt;
            wid_r  <= tidp_wid[s-1];
            rank_r <= tidp_rank[s-1];
            bdx_r  <= tidp_bdx[s-1];
            bdy_r  <= tidp_bdy[s-1];
        end
        assign tidp_tid[s]   = tid_r;
        assign tidp_valid[s] = v_r;
        assign tidp_wid[s]   = wid_r;
        assign tidp_rank[s]  = rank_r;
        assign tidp_bdx[s]   = bdx_r;
        assign tidp_bdy[s]   = bdy_r;
    end
    assign frag_inflight   = 1'b0;
    assign is_frag_warp    = 1'b0;
    assign frag_stamps_sel = '0;
    assign cta_warp_write          = tidp_valid[TID_STAGES];
    assign cta_warp_waddr          = tidp_wid[TID_STAGES];
    assign cta_warp_wdata.cta_rank = tidp_rank[TID_STAGES];
    for (genvar i = 0; i < 4; ++i) begin : g_lane_launch
        cta_lane_t lane_compute;
        assign lane_compute = LANE_LAUNCH_BITS'(tidp_tid[TID_STAGES][i]);
        assign cta_warp_wdata.lane_launch[i] = lane_compute;
    end
    assign cta_ctx_write = cta_fire;
    assign cta_ctx_waddr = cta_csrs.cta_id;
    assign cta_ctx_wdata.cta_size  = cta_csrs.cta_size;
    assign cta_ctx_wdata.block_idx = cta_csrs.block_idx;
    assign cta_ctx_wdata.block_dim = cta_csrs.block_dim;
    assign cta_ctx_wdata.grid_dim  = cta_csrs.grid_dim;
    assign cta_ctx_wdata.param     = cta_csrs.param;
    assign cta_ctx_wdata.lmem_addr = cta_csrs.lmem_addr;
    assign cta_ctx_wdata.cluster_size = cta_csrs.cluster_size;
    assign cta_ctx_wdata.entry     = cta_csrs.entry;
    assign cta_warp_raddr = csr_rd_wid;
    assign cta_ctx_raddr  = csr_rd_cta_id;
    assign cta_rd_csrs.cta_id     = csr_rd_cta_id;
    assign cta_rd_csrs.cta_rank   = cta_warp_rdata.cta_rank;
    assign cta_rd_lane = cta_warp_rdata.lane_launch;
    assign cta_rd_csrs.cta_size   = cta_ctx_rdata.cta_size;
    assign cta_rd_csrs.block_idx  = cta_ctx_rdata.block_idx;
    assign cta_rd_csrs.block_dim  = cta_ctx_rdata.block_dim;
    assign cta_rd_csrs.grid_dim   = cta_ctx_rdata.grid_dim;
    assign cta_rd_csrs.param      = cta_ctx_rdata.param;
    assign cta_rd_csrs.lmem_addr  = cta_ctx_rdata.lmem_addr;
    assign cta_rd_csrs.cluster_size = cta_ctx_rdata.cluster_size;
    assign cta_rd_csrs.entry      = cta_ctx_rdata.entry;
    reg [4-1:0][NCTA_WIDTH-1:0] cta_id_per_warp_r;
    always @(posedge clk) begin
        if (cta_fire) begin
            cta_id_per_warp_r[cta_wid] <= cta_csrs.cta_id;
        end
    end
    assign schedule_cta_id = cta_id_per_warp_r[schedule_wid];
endmodule
