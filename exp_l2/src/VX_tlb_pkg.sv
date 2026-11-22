package VX_tlb_pkg;
    localparam TLB_PT_LEVELS   = 2;
    localparam TLB_LEVEL_BITS  = $clog2(4096 / 4);
    localparam TLB_VPN_WIDTH   = TLB_PT_LEVELS * TLB_LEVEL_BITS;
    localparam TLB_PPN_WIDTH   = 32 - 12;
    localparam TLB_FLAGS_WIDTH = 8;
    localparam TLB_LEVEL_WIDTH = ((($clog2(TLB_PT_LEVELS)) > 0) ? ($clog2(TLB_PT_LEVELS)) : 1);
    typedef enum logic [1:0] {
        TLB_ACC_RD = 2'd0,
        TLB_ACC_WR = 2'd1,
        TLB_ACC_EX = 2'd2
    } tlb_access_e;
    typedef struct packed {
        logic [TLB_LEVEL_WIDTH-1:0] level;
        logic [TLB_VPN_WIDTH-1:0]   vpn;
        logic [TLB_PPN_WIDTH-1:0]   ppn;
        logic [TLB_FLAGS_WIDTH-1:0] flags;
    } tlb_entry_t;
    /*verilator lint_off UNUSEDPARAM*/ 
    localparam TLB_FLAG_V = 0;
    /*verilator lint_on UNUSEDPARAM*/ 
    localparam TLB_FLAG_R = 1;
    localparam TLB_FLAG_W = 2;
    localparam TLB_FLAG_X = 3;
    localparam TLB_FLAG_U = 4;
    function automatic logic tlb_perm_ok (
        input logic [TLB_FLAGS_WIDTH-1:0] flags,
        input tlb_access_e acc,
        input logic amo
    );
        logic want_w = (acc == TLB_ACC_WR) || amo;
        logic want_x = (acc == TLB_ACC_EX);
        tlb_perm_ok = flags[TLB_FLAG_U]
                   && (!want_w || flags[TLB_FLAG_W])
                   && (!want_x || flags[TLB_FLAG_X])
                   && ( want_w || want_x || flags[TLB_FLAG_R]);
    endfunction
    function automatic logic [TLB_VPN_WIDTH-1:0] tlb_vpn_mask (input logic [TLB_LEVEL_WIDTH-1:0] level);
        tlb_vpn_mask = {TLB_VPN_WIDTH{1'b1}} << (level * TLB_LEVEL_BITS);
    endfunction
endpackage
