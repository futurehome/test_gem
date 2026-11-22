module VX_ptw_cache import VX_tlb_pkg::*; #(
    parameter NUM_ENTRIES = 16
) (
    input wire clk,
    input wire reset,
    input  wire [TLB_VPN_WIDTH-1:0]  probe_vpn,
    output wire                      probe_hit,
    output wire [TLB_PPN_WIDTH-1:0]  probe_ppn,
    input  wire                      wr_valid,
    input  wire [TLB_VPN_WIDTH-1:0]  wr_vpn,
    input  wire [TLB_PPN_WIDTH-1:0]  wr_ppn,
    input  wire                      flush
);
    localparam TAG_WIDTH = TLB_VPN_WIDTH - TLB_LEVEL_BITS;
    localparam IDX_WIDTH = $clog2(NUM_ENTRIES);
    wire [TAG_WIDTH-1:0] probe_tag = probe_vpn[TLB_VPN_WIDTH-1:TLB_LEVEL_BITS];
    wire [TAG_WIDTH-1:0] wr_tag    = wr_vpn[TLB_VPN_WIDTH-1:TLB_LEVEL_BITS];
    wire [IDX_WIDTH-1:0] probe_idx = probe_tag[IDX_WIDTH-1:0];
    wire [IDX_WIDTH-1:0] wr_idx    = wr_tag[IDX_WIDTH-1:0];
    reg [NUM_ENTRIES-1:0]                 valid_r;
    reg [TAG_WIDTH-1:0]                   tag_r [NUM_ENTRIES];
    reg [TLB_PPN_WIDTH-1:0]               ppn_r [NUM_ENTRIES];
    always @(posedge clk) begin
        if (reset || flush) begin
            valid_r <= '0;
        end else if (wr_valid) begin
            valid_r[wr_idx] <= 1'b1;
        end
    end
    always @(posedge clk) begin
        if (wr_valid) begin
            tag_r[wr_idx] <= wr_tag;
            ppn_r[wr_idx] <= wr_ppn;
        end
    end
    assign probe_hit = valid_r[probe_idx] && (tag_r[probe_idx] == probe_tag);
    assign probe_ppn = ppn_r[probe_idx];
endmodule
