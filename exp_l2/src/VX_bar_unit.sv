module VX_bar_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire                clk,
    input wire                reset,
    input wire                req_valid,
    input wire [NW_WIDTH-1:0] req_wid,
    input barrier_t           req_data,
    input wire [BAR_ADDR_W-1:0] read_addr,  
    output wire               read_phase,   
    VX_gbar_bus_if gbar_bus_if,
    input wire [4-1:0] active_warps,
    output wire               unlock_valid,  
    output wire [4-1:0] unlock_mask  
);
    localparam EVENT_WIDTH = $clog2(32 + 1);
    localparam BAR_STATEW = 4 + NW_WIDTH + EVENT_WIDTH;
    localparam GBAR_REQW = NB_WIDTH + NC_WIDTH;
    localparam USE_GBAR = (1 > 1);
    logic [4-1:0] mask_r, mask_n;
    logic [NW_WIDTH-1:0]   count_r, count_n;
    logic [EVENT_WIDTH-1:0] events_r, events_n;
    logic                  phase_r, phase_n;
    logic                  unlock_valid_n;
    logic [4-1:0] unlock_mask_n;
    logic [8-1:0] gbar_pending_r, gbar_pending_n;
    logic [8-1:0] gbar_pending_phase_r, gbar_pending_phase_n;
    logic [8-1:0][4-1:0] gbar_waiters_r, gbar_waiters_n;
    logic gbar_enqueue;
    logic [NB_WIDTH-1:0] gbar_enqueue_id;
    logic [NC_WIDTH-1:0] gbar_enqueue_size_m1;
    wire gbar_rsp_ready = ~req_valid;
    wire gbar_rsp_fire = gbar_bus_if.rsp_valid && gbar_rsp_ready;
    wire gbar_rsp_apply = USE_GBAR && gbar_rsp_fire && gbar_pending_r[gbar_bus_if.rsp_data.id];
    wire [4-1:0] wait_mask = ((4)'(1) << req_wid) | mask_r;
    wire [NW_WIDTH-1:0] next_count  = count_r + NW_WIDTH'(1);
    wire next_phase  = ~phase_r;
    always @(*) begin
        mask_n  = mask_r;
        count_n = count_r;
        events_n = events_r;
        phase_n = phase_r;
        unlock_valid_n = 0;
        unlock_mask_n = 'x;
        gbar_pending_n = gbar_pending_r;
        gbar_pending_phase_n = gbar_pending_phase_r;
        gbar_waiters_n = gbar_waiters_r;
        gbar_enqueue = 0;
        gbar_enqueue_id = 'x;
        gbar_enqueue_size_m1 = 'x;
        if (req_valid && ~req_data.is_global) begin
            if (req_data.is_event) begin
                if (req_data.phase) begin
                    events_n = events_r + EVENT_WIDTH'(req_data.size_m1) + EVENT_WIDTH'(1);
                end else begin
                    events_n = events_r - EVENT_WIDTH'(1);
                end
                if ((req_data.phase == 0) && (events_r == EVENT_WIDTH'(1)) && (count_r == 0)) begin
                    mask_n = '0;
                    unlock_valid_n = 1;  
                    unlock_mask_n = mask_r;
                    phase_n = next_phase;  
                end
            end else if (req_data.is_arrive) begin
                if (count_r == NW_WIDTH'(req_data.size_m1)) begin
                    count_n = '0;
                    if (events_r == 0) begin
                        mask_n = '0;
                        unlock_valid_n = 1;  
                        unlock_mask_n = req_data.is_sync ? wait_mask : mask_r;
                        phase_n = next_phase;  
                    end else if (req_data.is_sync) begin
                        mask_n = wait_mask;
                    end
                end else begin
                    count_n = next_count;
                    if (req_data.is_sync) begin
                        mask_n = wait_mask;
                    end
                end
            end else begin
                if (req_data.phase != phase_r) begin
                    unlock_valid_n = 1;  
                    unlock_mask_n = (4)'(1) << req_wid;
                end else begin
                    mask_n = wait_mask;
                end
            end
        end
        if (USE_GBAR) begin
            if (req_valid && req_data.is_global) begin
                if (req_data.is_event) begin
                    if (req_data.phase) begin
                        events_n = events_r + EVENT_WIDTH'(req_data.size_m1) + EVENT_WIDTH'(1);
                    end else begin
                        events_n = events_r - EVENT_WIDTH'(1);
                    end
                    if ((req_data.phase == 0) && (events_r == EVENT_WIDTH'(1)) && (wait_mask == active_warps)) begin
                        mask_n = '0;
                        gbar_enqueue = 1;  
                        gbar_enqueue_id = req_data.id;
                        gbar_enqueue_size_m1 = NC_WIDTH'(count_r);  
                    end
                end else if (req_data.is_arrive) begin
                    count_n = NW_WIDTH'(req_data.size_m1);  
                    if (req_data.is_sync) begin
                        gbar_waiters_n[req_data.id][req_wid] = 1;
                    end
                    if (wait_mask == active_warps && events_r == 0) begin
                        mask_n = '0;
                        gbar_enqueue = 1;  
                        gbar_enqueue_id = req_data.id;
                        gbar_enqueue_size_m1 = NC_WIDTH'(req_data.size_m1);
                    end else begin
                        mask_n = wait_mask;
                    end
                end else begin
                    if (req_data.phase != phase_r) begin
                        unlock_valid_n = 1;  
                        unlock_mask_n = (4)'(1) << req_wid;
                    end else begin
                        gbar_waiters_n[req_data.id][req_wid] = 1;
                    end
                end
            end
            if (gbar_rsp_apply) begin
                unlock_valid_n = (gbar_waiters_r[gbar_bus_if.rsp_data.id] != '0);
                unlock_mask_n = gbar_waiters_r[gbar_bus_if.rsp_data.id];
                gbar_waiters_n[gbar_bus_if.rsp_data.id] = '0;
                gbar_pending_n[gbar_bus_if.rsp_data.id] = 0;
            end
            if (gbar_enqueue) begin
                gbar_pending_n[gbar_enqueue_id] = 1;
                gbar_pending_phase_n[gbar_enqueue_id] = phase_r;
            end
        end
    end
    wire [BAR_STATEW-1:0] store_state_rdata;
    wire                  store_phase_rdata;
    wire [BAR_ADDR_W-1:0] store_raddr = read_addr;
    reg [BAR_ADDR_W-1:0]  store_waddr;
    wire [BAR_STATEW-1:0] store_state_wdata = {mask_n, count_n, events_n};
    wire                  store_state_write = req_valid;
    wire [BAR_ADDR_W-1:0] store_phase_waddr = gbar_rsp_apply ? BAR_ADDR_W'(gbar_bus_if.rsp_data.id) : store_waddr;
    wire                  store_phase_wdata = gbar_rsp_apply ? ~gbar_pending_phase_r[gbar_bus_if.rsp_data.id] : phase_n;
    wire                  store_phase_write = req_valid || gbar_rsp_apply;
    VX_dp_ram #(
        .DATAW    (BAR_STATEW),
        .SIZE     (1 << BAR_ADDR_BITS),
        .RDW_MODE ("W"),
        .OUT_REG  (1)
    ) barrier_state_store (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (store_state_write),
        .wren  (1'b1),
        .raddr (store_raddr),
        .waddr (store_waddr),
        .wdata (store_state_wdata),
        .rdata (store_state_rdata)
    );
    VX_dp_ram #(
        .DATAW    (1),
        .SIZE     (1 << BAR_ADDR_BITS),
        .RDW_MODE ("W"),
        .RADDR_REG(1)
    ) barrier_phase_store (
        .clk   (clk),
        .reset (reset),
        .read  (1'b1),
        .write (store_phase_write),
        .wren  (1'b1),
        .raddr (store_raddr),
        .waddr (store_phase_waddr),
        .wdata (store_phase_wdata),
        .rdata (store_phase_rdata)
    );
    reg [(1 << BAR_ADDR_BITS)-1:0] store_valids;
    wire is_phase_rdw_hazard = store_phase_write && (store_phase_waddr == store_raddr);
    wire store_phase_rdata_v = store_valids[store_raddr] ? store_phase_rdata : '0;
    always @(posedge clk) begin
        if (reset) begin
            store_valids <= '0;
            phase_r <= '0;
        end else begin
            if (store_state_write) begin
                store_valids[store_waddr] <= 1'b1;
            end
            phase_r <= is_phase_rdw_hazard ? store_phase_wdata : store_phase_rdata_v;
        end
        store_waddr <= store_raddr;
    end
    assign {mask_r, count_r, events_r} = store_valids[store_waddr] ? store_state_rdata : '0;
    wire phase_async = is_phase_rdw_hazard ? store_phase_wdata : store_phase_rdata_v;
    reg unlock_valid_r;
    reg [4-1:0] unlock_mask_r;
    always @(posedge clk) begin
        if (reset) begin
            unlock_valid_r <= 0;
        end else begin
            unlock_valid_r <= unlock_valid_n;
        end
        unlock_mask_r <= unlock_mask_n;
    end
    assign read_phase   = phase_async;
    assign unlock_valid = unlock_valid_r;
    assign unlock_mask  = unlock_mask_r;
    always @(posedge clk) begin
        if (reset) begin
            gbar_pending_r <= '0;
            gbar_pending_phase_r <= '0;
            gbar_waiters_r <= '0;
        end else begin
            gbar_pending_r <= gbar_pending_n;
            gbar_pending_phase_r <= gbar_pending_phase_n;
            gbar_waiters_r <= gbar_waiters_n;
        end
    end
    if (USE_GBAR) begin : g_gbar
        wire [GBAR_REQW-1:0] req_queue_data;
        wire req_empty, req_alm_empty;
        wire req_pop = ~req_empty && gbar_bus_if.req_ready;
        VX_fifo_queue #(
            .DATAW  (GBAR_REQW),
            .DEPTH  (1 << NB_WIDTH),
            .LUTRAM (1)
        ) req_queue (
            .clk     (clk),
            .reset   (reset),
            .push    (gbar_enqueue),
            .pop     (req_pop),
            .data_in ({gbar_enqueue_id, gbar_enqueue_size_m1}),
            .data_out(req_queue_data),
            .empty   (req_empty),
            .alm_empty(req_alm_empty),
            . alm_full (),
            . full (),
            . size ()
        );
        reg gbar_req_valid_r;
        always @(posedge clk) begin
            if (reset) begin
                gbar_req_valid_r <= 0;
            end else begin
                gbar_req_valid_r <= gbar_enqueue | (req_pop ? ~req_alm_empty : ~req_empty);
            end
        end
        assign gbar_bus_if.req_valid        = gbar_req_valid_r;
        assign {gbar_bus_if.req_data.id, gbar_bus_if.req_data.size_m1} = req_queue_data;
        assign gbar_bus_if.req_data.core_id = NC_WIDTH'(CORE_ID % 1);
        assign gbar_bus_if.rsp_ready        = gbar_rsp_ready;
    end else begin : g_nogbar
        assign gbar_bus_if.req_valid = 0;
        assign gbar_bus_if.req_data  = 'x;
        assign gbar_bus_if.rsp_ready = 0;
    end
endmodule
