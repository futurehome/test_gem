module VX_scheduler import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_warp_ctl_if    warp_ctl_if,
    VX_branch_ctl_if  branch_ctl_if [1],
    VX_decode_sched_if decode_sched_if,
    VX_issue_sched_if issue_sched_if [1],
    VX_commit_sched_if commit_sched_if,
    VX_kmu_bus_if     kmu_bus_if,
    VX_schedule_if   schedule_if,
    VX_sched_csr_if  sched_csr_if,
    VX_gbar_bus_if   gbar_bus_if,
    output wire             busy
);
    reg [4-1:0] active_warps, active_warps_n;  
    reg [4-1:0] stalled_warps, stalled_warps_n;  
    reg [4-1:0][4-1:0] thread_masks, thread_masks_n;
    reg [4-1:0][PC_BITS-1:0] warp_pcs, warp_pcs_n;
    reg [4-1:0][32-1:0] mscratch_r;
    reg [4-1:0][32-1:0] mstatus_r, mtvec_r, mepc_r, mcause_r, mtval_r;
    wire [NW_WIDTH-1:0]     schedule_wid;
    wire [4-1:0] schedule_tmask;
    wire [PC_BITS-1:0]      schedule_pc;
    wire                    schedule_valid;
    wire                    schedule_ready;
    wire cta_fire;
    wire [NW_WIDTH-1:0] cta_wid;
    wire [PC_BITS-1:0] cta_PC;
    wire [4-1:0] cta_tmask;
    wire [32-1:0] cta_param;
    wire cta_dispatcher_busy;
    wire cta_init;
    cta_csrs_t                                              cta_rd_csrs;
    cta_lane_t [4-1:0] cta_rd_lane;
    wire [NCTA_WIDTH-1:0]                                   schedule_cta_id;
    wire cta_warp_done = warp_ctl_if.tmc_valid && (warp_ctl_if.tmc.tmask == 0);
    VX_cta_dispatch #(
        .INSTANCE_ID ("")
    ) cta_dispatcher (
        .clk        (clk),
        .reset      (reset),
        .kmu_bus_if (kmu_bus_if),
        .active_warps(active_warps),
        .warp_done  (cta_warp_done),
        .warp_done_wid(warp_ctl_if.wid),
        .cta_fire   (cta_fire),
        .cta_wid    (cta_wid),
        .cta_PC     (cta_PC),
        .cta_tmask  (cta_tmask),
        .cta_param  (cta_param),
        .cta_init   (cta_init),
        .csr_rd_wid (sched_csr_if.csr_rd_wid),
        .csr_rd_cta_id(sched_csr_if.csr_rd_cta_id),
        .cta_rd_csrs(cta_rd_csrs),
        .cta_rd_lane(cta_rd_lane),
        .schedule_wid(schedule_wid),
        .schedule_cta_id(schedule_cta_id),
        .busy       (cta_dispatcher_busy)
    );
    assign sched_csr_if.cta_csrs = cta_rd_csrs;
    assign sched_csr_if.cta_lane = cta_rd_lane;
    assign sched_csr_if.mscratch  = mscratch_r[sched_csr_if.csr_rd_wid];
    assign sched_csr_if.csr_mstatus = mstatus_r[sched_csr_if.csr_rd_wid];
    assign sched_csr_if.csr_mtvec   = mtvec_r  [sched_csr_if.csr_rd_wid];
    assign sched_csr_if.csr_mepc    = mepc_r   [sched_csr_if.csr_rd_wid];
    assign sched_csr_if.csr_mcause  = mcause_r [sched_csr_if.csr_rd_wid];
    assign sched_csr_if.csr_mtval   = mtval_r  [sched_csr_if.csr_rd_wid];
    wire                    join_valid;
    wire                    join_is_dvg;
    wire                    join_is_else;
    wire [NW_WIDTH-1:0]     join_wid;
    wire [4-1:0] join_tmask;
    wire [PC_BITS-1:0]      join_pc;
    reg [PERF_CTR_BITS-1:0] cycles;
    wire schedule_fire = schedule_valid && schedule_ready;
    wire schedule_if_fire = schedule_if.valid && schedule_if.ready;
    wire [1-1:0]               branch_valid;
    wire [1-1:0][NW_WIDTH-1:0] branch_wid;
    wire [1-1:0]               branch_taken;
    wire [1-1:0][PC_BITS-1:0]  branch_dest;
    wire [1-1:0]               branch_is_trap;
    wire [1-1:0]               branch_is_mret;
    wire [1-1:0][3:0]          branch_trap_cause;
    for (genvar i = 0; i < 1; ++i) begin : g_branch_init
        assign branch_valid[i]      = branch_ctl_if[i].valid;
        assign branch_wid[i]        = branch_ctl_if[i].wid;
        assign branch_taken[i]      = branch_ctl_if[i].taken;
        assign branch_dest[i]       = branch_ctl_if[i].dest;
        assign branch_is_trap[i]    = branch_ctl_if[i].is_trap;
        assign branch_is_mret[i]    = branch_ctl_if[i].is_mret;
        assign branch_trap_cause[i] = branch_ctl_if[i].trap_cause;
    end
    wire [4-1:0] bar_unlock_mask;
    wire bar_unlock_valid;
    wspawn_t wspawn;
    reg wspawn_valid;
    reg [NW_WIDTH-1:0] wspawn_wid;
    reg is_single_warp;
    wire [$clog2(4+1)-1:0] active_warps_cnt;
    VX_popcount #( 
        .N ($bits(active_warps)), 
        .MODEL (1) 
    ) __pop_count_ex0 ( 
        .data_in  (active_warps), 
        .data_out (active_warps_cnt) 
    );
     always @(*) begin
        active_warps_n  = active_warps;
        stalled_warps_n = stalled_warps;
        thread_masks_n  = thread_masks;
        warp_pcs_n      = warp_pcs;
        if (cta_fire) begin
            active_warps_n[cta_wid] = 1;
            warp_pcs_n[cta_wid] = cta_init ? cta_PC : (warp_pcs[cta_wid] - from_fullPC(32'(20)));
            thread_masks_n[cta_wid] = cta_tmask;
        end
        if (decode_sched_if.valid && decode_sched_if.unlock) begin
            stalled_warps_n[decode_sched_if.wid] = 0;
        end
        if (wspawn_valid && is_single_warp) begin
            active_warps_n |= wspawn.wmask;
            for (integer i = 0; i < 4; ++i) begin
                if (wspawn.wmask[i] && (NW_WIDTH'(i) != wspawn_wid)) begin
                    thread_masks_n[i][0] = 1;
                    warp_pcs_n[i] = wspawn.pc;
                end
            end
            stalled_warps_n[wspawn_wid] = 0;  
        end
        if (warp_ctl_if.tmc_valid) begin
            active_warps_n[warp_ctl_if.wid]  = (warp_ctl_if.tmc.tmask != 0);
            thread_masks_n[warp_ctl_if.wid]  = warp_ctl_if.tmc.tmask;
            stalled_warps_n[warp_ctl_if.wid] = 0;  
        end
        if (warp_ctl_if.split_valid) begin
            if (warp_ctl_if.split.is_dvg) begin
                thread_masks_n[warp_ctl_if.wid] = warp_ctl_if.split.then_tmask;
            end
            stalled_warps_n[warp_ctl_if.wid] = 0;  
        end
        if (join_valid) begin
            if (join_is_dvg) begin
                if (join_is_else) begin
                    warp_pcs_n[join_wid] = join_pc;
                end
                thread_masks_n[join_wid] = join_tmask;
            end
            stalled_warps_n[join_wid] = 0;  
        end
        if (bar_unlock_valid) begin
            stalled_warps_n &= ~bar_unlock_mask;
        end
        if (warp_ctl_if.wsync_valid) begin
            stalled_warps_n[warp_ctl_if.wid] = 0;
        end
        for (integer i = 0; i < 1; ++i) begin
            if (branch_valid[i]) begin
                if (branch_is_trap[i]) begin
                    warp_pcs_n[branch_wid[i]] = from_fullPC(mtvec_r[branch_wid[i]] & ~32'(3));
                end else if (branch_is_mret[i]) begin
                    warp_pcs_n[branch_wid[i]] = from_fullPC(mepc_r[branch_wid[i]]);
                end else if (branch_taken[i]) begin
                    warp_pcs_n[branch_wid[i]] = branch_dest[i];
                end
                stalled_warps_n[branch_wid[i]] = 0;  
            end
        end
        if (schedule_fire) begin
            stalled_warps_n[schedule_wid] = 1;
        end
        if (schedule_if_fire) begin
            warp_pcs_n[schedule_if.data.wid] = schedule_if.data.PC + from_fullPC(32'(4));
        end
    end
    always @(posedge clk) begin
        if (reset) begin
            stalled_warps   <= '0;
            warp_pcs        <= '0;
            active_warps    <= '0;
            thread_masks    <= '0;
            cycles          <= '0;
            wspawn_valid    <=  0;
            warp_pcs        <= '0;
            active_warps    <= '0;
            thread_masks    <= '0;
            is_single_warp  <= 0;
            mscratch_r      <= '0;
            mstatus_r       <= '0;
            mtvec_r         <= '0;
            mepc_r          <= '0;
            mcause_r        <= '0;
            mtval_r         <= '0;
        end else begin
            active_warps   <= active_warps_n;
            stalled_warps  <= stalled_warps_n;
            thread_masks   <= thread_masks_n;
            warp_pcs       <= warp_pcs_n;
            is_single_warp <= (active_warps_cnt == $bits(active_warps_cnt)'(1));
            if (warp_ctl_if.wspawn_valid) begin
                wspawn_valid <= 1;
                wspawn.wmask <= warp_ctl_if.wspawn.wmask;
                wspawn.pc    <= warp_ctl_if.wspawn.pc;
                wspawn_wid   <= warp_ctl_if.wid;
            end
            if (wspawn_valid && is_single_warp) begin
                wspawn_valid <= 0;
                for (integer i = 0; i < 4; ++i) begin
                    if (wspawn.wmask[i] && (NW_WIDTH'(i) != wspawn_wid)) begin
                        mscratch_r[i] <= mscratch_r[wspawn_wid];
                    end
                end
            end
            if (cta_fire) begin
                mscratch_r[cta_wid] <= cta_param;
            end
            if (sched_csr_if.csr_wr_valid) begin
                mscratch_r[sched_csr_if.csr_wr_wid] <= sched_csr_if.csr_wr_data;
            end
            if (sched_csr_if.trap_csr_wr_valid[0]) begin
                mstatus_r[sched_csr_if.csr_wr_wid] <= sched_csr_if.trap_csr_wr_data;
            end
            if (sched_csr_if.trap_csr_wr_valid[1]) begin
                mtvec_r  [sched_csr_if.csr_wr_wid] <= sched_csr_if.trap_csr_wr_data;
            end
            if (sched_csr_if.trap_csr_wr_valid[2]) begin
                mepc_r   [sched_csr_if.csr_wr_wid] <= sched_csr_if.trap_csr_wr_data;
            end
            if (sched_csr_if.trap_csr_wr_valid[3]) begin
                mcause_r [sched_csr_if.csr_wr_wid] <= sched_csr_if.trap_csr_wr_data;
            end
            if (sched_csr_if.trap_csr_wr_valid[4]) begin
                mtval_r  [sched_csr_if.csr_wr_wid] <= sched_csr_if.trap_csr_wr_data;
            end
            for (integer i = 0; i < 1; ++i) begin
                if (branch_valid[i] && branch_is_trap[i]) begin
                    mepc_r  [branch_wid[i]] <= to_fullPC(branch_dest[i]);
                    mcause_r[branch_wid[i]] <= 32'(branch_trap_cause[i]);
                    mtval_r [branch_wid[i]] <= '0;
                end
            end
            if (busy) begin
                cycles <= cycles + 1;
            end
        end
    end
    VX_bar_unit #(
        .INSTANCE_ID (""),
        .CORE_ID     (CORE_ID)
    ) bar_unit (
        .clk        (clk),
        .reset      (reset),
        .req_valid  (warp_ctl_if.bar_valid),
        .req_wid    (warp_ctl_if.wid),
        .req_data   (warp_ctl_if.bar),
        .read_addr  (warp_ctl_if.bar_addr),
        .read_phase (warp_ctl_if.bar_phase),
        .active_warps(active_warps),
        .gbar_bus_if(gbar_bus_if),
        .unlock_valid(bar_unlock_valid),
        .unlock_mask(bar_unlock_mask)
    );
    VX_split_join #(
        .INSTANCE_ID (""),
        .OUT_REG     (1)
    ) split_join (
        .clk        (clk),
        .reset      (reset),
        .split_valid(warp_ctl_if.split_valid),
        .sjoin_valid(warp_ctl_if.sjoin_valid),
        .wid        (warp_ctl_if.wid),
        .split      (warp_ctl_if.split),
        .sjoin      (warp_ctl_if.sjoin),
        .join_valid (join_valid),
        .join_is_dvg(join_is_dvg),
        .join_is_else(join_is_else),
        .join_wid   (join_wid),
        .join_tmask (join_tmask),
        .join_pc    (join_pc),
        .stack_wid  (warp_ctl_if.dvstack_wid),
        .stack_ptr  (warp_ctl_if.dvstack_ptr)
    );
    wire [4-1:0] ready_warps = active_warps & ~stalled_warps;
    localparam IBUF_CW = $clog2(4 + 1);
    wire [4-1:0] schedule_onehot;
    logic [4-1:0] ibuf_full, ibuf_full_n;
    for (genvar i = 0; i < 4; ++i) begin : g_ibuf_cnt
        logic [IBUF_CW-1:0] size_r, size_n;
        wire incr = schedule_fire && schedule_onehot[i];
        wire decr = schedule_if.ibuf_pop[i];
        assign size_n = size_r + IBUF_CW'(incr) - IBUF_CW'(decr);
        assign ibuf_full_n[i] = (size_n == IBUF_CW'(4));
        always @(posedge clk) begin
            if (reset) begin
                size_r       <= '0;
                ibuf_full[i] <= 1'b0;
            end else begin
                size_r       <= size_n;
                ibuf_full[i] <= ibuf_full_n[i];
            end
        end
    end
    wire [4-1:0] preferred_warps = ready_warps & ~ibuf_full;
    reg all_ibuf_full;
    always @(posedge clk) begin
        if (reset) all_ibuf_full <= 1'b0;
        else all_ibuf_full <= (& ibuf_full_n);
    end
    wire [4-1:0] schedule_warps = all_ibuf_full ? ready_warps : preferred_warps;
    VX_priority_encoder #(
        .N (4)
    ) wid_select (
        .data_in   (schedule_warps),
        .index_out (schedule_wid),
        .valid_out (schedule_valid),
        .onehot_out(schedule_onehot)
    );
    wire [4-1:0][(4 + PC_BITS)-1:0] schedule_data;
    for (genvar i = 0; i < 4; ++i) begin : g_schedule_data
        assign schedule_data[i] = {thread_masks[i], warp_pcs[i]};
    end
    assign {schedule_tmask, schedule_pc} = {
        schedule_data[schedule_wid][(4 + PC_BITS)-1:(4 + PC_BITS)-4],
        schedule_data[schedule_wid][(4 + PC_BITS)-5:0]
    };
    wire [UUID_WIDTH-1:0] instr_uuid;
    assign instr_uuid = '0;
    VX_elastic_buffer #(
        .DATAW (4 + PC_BITS + NW_WIDTH + NCTA_WIDTH + UUID_WIDTH),
        .SIZE  (2),   
        .OUT_REG (1)  
    ) out_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (schedule_valid),
        .ready_in  (schedule_ready),
        .data_in   ({schedule_tmask, schedule_pc, schedule_wid, schedule_cta_id, instr_uuid}),
        .data_out  ({schedule_if.data.tmask, schedule_if.data.PC, schedule_if.data.wid, schedule_if.data.cta_id, schedule_if.data.uuid}),
        .valid_out (schedule_if.valid),
        .ready_out (schedule_if.ready)
    );
    reg [PERF_CTR_BITS-1:0] instret;
    wire [4-1:0] committed_warps_v = commit_sched_if.committed_warps;
    wire [$clog2(4+1)-1:0] committed_warps_cnt_v;
    VX_popcount #( 
        .N ($bits(committed_warps_v)), 
        .MODEL (1) 
    ) __pop_count_excwc ( 
        .data_in  (committed_warps_v), 
        .data_out (committed_warps_cnt_v) 
    );
    always @(posedge clk) begin
        if (reset) begin
            instret <= '0;
        end else begin
            instret <= instret + PERF_CTR_BITS'(committed_warps_cnt_v);
        end
    end
    wire [4-1:0] pending_warp_empty;
    wire [4-1:0] pending_warp_alm_empty;
    for (genvar i = 0; i < 4; ++i) begin : g_pending_warps
        localparam logic [ISSUE_ISW_W-1:0] isw = wid_to_isw(i);
        localparam logic [ISSUE_WIS_W-1:0] wis = wid_to_wis(i);
        VX_pending_size #(
            .SIZE      (256),
            .ALM_EMPTY (1)
        ) per_warp_ctr (
            .clk       (clk),
            .reset     (reset),
            .incr      (issue_sched_if[isw].valid && (issue_sched_if[isw].wis == ISSUE_WIS_W'(wis))),
            .decr      (commit_sched_if.committed_warps[i]),
            .empty     (pending_warp_empty[i]),
            .alm_empty (pending_warp_alm_empty[i]),
            . full (),
            . alm_full (),
            . size ()
        );
    end
    wire busy_buf;
    VX_pipe_register #( 
        .DATAW  ($bits(busy_buf)), 
        .RESETW (1), 
        .DEPTH  (1) 
    ) __buffer_ex0 ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  ((active_warps_n != 0 || ~(&pending_warp_empty))), 
        .data_out (busy_buf) 
    );
    assign busy = busy_buf || cta_dispatcher_busy;
    assign warp_ctl_if.warp_pending_alm_empty = pending_warp_alm_empty;
    assign sched_csr_if.cycles = cycles;
    assign sched_csr_if.instret = instret;
    assign sched_csr_if.active_warps = active_warps;
    assign sched_csr_if.thread_masks = thread_masks;
    reg [31:0] timeout_ctr;
    reg timeout_enable;
    always @(posedge clk) begin
        if (reset) begin
            timeout_ctr    <= '0;
            timeout_enable <= 0;
        end else begin
            if (decode_sched_if.valid && decode_sched_if.unlock) begin
                timeout_enable <= 1;
            end
            if (timeout_enable && active_warps !=0 && active_warps == stalled_warps) begin
                timeout_ctr <= timeout_ctr + 1;
            end else if (active_warps == 0 || active_warps != stalled_warps) begin
                timeout_ctr <= '0;
            end
        end
    end
    localparam SCHED_STALL_TIMEOUT = STALL_TIMEOUT;
endmodule
