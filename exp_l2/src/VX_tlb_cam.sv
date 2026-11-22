module VX_tlb_cam import VX_tlb_pkg::*; #(
    parameter NUM_REQS = 4,
    parameter TLB_SIZE  = 16
) (
    input wire clk,
    input wire reset,
    input  wire [NUM_REQS-1:0][TLB_VPN_WIDTH-1:0] lookup_vpn,
    output wire [NUM_REQS-1:0]                     lookup_hit,
    output wire [NUM_REQS-1:0][TLB_PPN_WIDTH-1:0]  lookup_ppn,
    output wire [NUM_REQS-1:0][TLB_FLAGS_WIDTH-1:0] lookup_flags,
    input  wire [NUM_REQS-1:0][$bits(tlb_access_e)-1:0] lookup_acc,
    input  wire [NUM_REQS-1:0]                      lookup_amo,
    output wire [NUM_REQS-1:0]                      lookup_perm,
    output wire [NUM_REQS-1:0][TLB_PPN_WIDTH-1:0]  lookup_ppn_raw,
    output wire [NUM_REQS-1:0][TLB_LEVEL_WIDTH-1:0] lookup_level,
    input  wire [NUM_REQS-1:0]                     access_hit,
    input  wire                                     install_valid,
    input  tlb_entry_t                              install_entry,
    output wire                                     install_evict,
    input  wire                                     flush
);
    localparam IDX_W = $clog2(TLB_SIZE);
    tlb_entry_t             entries_r [TLB_SIZE];
    reg [TLB_SIZE-1:0]      valid_r;
    reg [TLB_SIZE-1:0]      mru_r;
    wire [NUM_REQS-1:0][IDX_W-1:0] hit_index;
    localparam SEL_W = TLB_PPN_WIDTH + TLB_FLAGS_WIDTH + TLB_LEVEL_WIDTH;
    wire [TLB_SIZE-1:0][SEL_W-1:0] entry_sel;
    for (genvar i = 0; i < TLB_SIZE; ++i) begin : g_entry_sel
        assign entry_sel[i] = {entries_r[i].ppn, entries_r[i].flags, entries_r[i].level};
    end
    for (genvar l = 0; l < NUM_REQS; ++l) begin : g_lookup
        wire [TLB_SIZE-1:0] hit_vec;
        for (genvar i = 0; i < TLB_SIZE; ++i) begin : g_match
            wire [TLB_VPN_WIDTH-1:0] mask = tlb_vpn_mask(entries_r[i].level);
            assign hit_vec[i] = valid_r[i]
                && ((entries_r[i].vpn & mask) == (lookup_vpn[l] & mask));
        end
        wire [TLB_SIZE-1:0] hit_onehot;
        VX_priority_encoder #(
            .N       (TLB_SIZE),
            .REVERSE (0)
        ) hit_enc (
            .data_in    (hit_vec),
            .onehot_out (hit_onehot),
            .index_out  (hit_index[l]),
            .valid_out  (lookup_hit[l])
        );
        wire [SEL_W-1:0] sel;
        VX_onehot_mux #(
            .DATAW (SEL_W),
            .N     (TLB_SIZE)
        ) sel_mux (
            .data_in  (entry_sel),
            .sel_in   (hit_onehot),
            .data_out (sel)
        );
        wire [TLB_SIZE-1:0] perm_vec;
        for (genvar i = 0; i < TLB_SIZE; ++i) begin : g_perm
            assign perm_vec[i] = tlb_perm_ok(entries_r[i].flags, tlb_access_e'(lookup_acc[l]), lookup_amo[l]);
        end
        assign lookup_perm[l] = (| (hit_onehot & perm_vec));
        wire [TLB_PPN_WIDTH-1:0]   sel_ppn   = sel[TLB_LEVEL_WIDTH+TLB_FLAGS_WIDTH +: TLB_PPN_WIDTH];
        wire [TLB_FLAGS_WIDTH-1:0] sel_flags = sel[TLB_LEVEL_WIDTH +: TLB_FLAGS_WIDTH];
        wire [TLB_LEVEL_WIDTH-1:0] sel_level = sel[0 +: TLB_LEVEL_WIDTH];
        wire [TLB_VPN_WIDTH-1:0]   low = lookup_vpn[l] & ~tlb_vpn_mask(sel_level);
        assign lookup_ppn[l]     = sel_ppn | TLB_PPN_WIDTH'(low);
        assign lookup_flags[l]   = sel_flags;
        assign lookup_ppn_raw[l] = sel_ppn;
        assign lookup_level[l]   = sel_level;
    end
    wire has_invalid = (| (~valid_r));
    wire has_non_mru = (| (valid_r & ~mru_r));
    reg [IDX_W-1:0] victim;
    always @(*) begin
        victim = '0;
        if (has_invalid) begin
            for (int i = TLB_SIZE-1; i >= 0; --i) begin
                if (!valid_r[i]) begin
                    victim = IDX_W'(i);
                end
            end
        end else if (has_non_mru) begin
            for (int i = TLB_SIZE-1; i >= 0; --i) begin
                if (!mru_r[i]) begin
                    victim = IDX_W'(i);
                end
            end
        end
    end
    wire all_mru = ~has_invalid && ~has_non_mru;
    assign install_evict = install_valid && valid_r[victim];
    always @(posedge clk) begin
        if (reset || flush) begin
            valid_r <= '0;
            mru_r   <= '0;
        end else begin
            for (int l = 0; l < NUM_REQS; ++l) begin
                if (access_hit[l]) begin
                    mru_r[hit_index[l]] <= 1'b1;
                end
            end
            if (install_valid) begin
                if (all_mru) begin
                    mru_r <= '0;
                end
                entries_r[victim] <= install_entry;
                valid_r[victim]   <= 1'b1;
                mru_r[victim]     <= 1'b1;
            end
        end
    end
endmodule
