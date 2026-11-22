module VX_ptw_walker import VX_gpu_pkg::*, VX_tlb_pkg::*; #(
    parameter PT_LEVELS  = 2,
    parameter DATA_SIZE  = DCACHE_WORD_SIZE,
    parameter TAG_WIDTH  = 1,
    parameter ADDR_WIDTH = 32 - $clog2(DATA_SIZE),
    parameter ATTR_WIDTH = MEM_ATTR_WIDTH,
    parameter ID_WIDTH   = 4,
    parameter [TAG_WIDTH-1:0] MEM_TAG = '0
) (
    input wire clk,
    input wire reset,
    input  wire                       req_valid,
    input  wire [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   req_id,
    input  tlb_access_e               req_access,
    input  wire                       req_amo,
    input  wire [TLB_VPN_WIDTH-1:0]   req_vpn,
    input  wire [TLB_PPN_WIDTH-1:0]   req_base_ppn,
    input  wire [TLB_LEVEL_WIDTH-1:0] req_level,
    output wire                       req_ready,
    output wire                       rsp_valid,
    output wire [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   rsp_id,
    output wire                       rsp_fault,
    output wire [TLB_LEVEL_WIDTH-1:0] rsp_level,
    output wire [TLB_PPN_WIDTH-1:0]   rsp_ppn,
    output wire [TLB_FLAGS_WIDTH-1:0] rsp_flags,
    input  wire                       rsp_ready,
    output wire                       wc_wr_valid,
    output wire [TLB_VPN_WIDTH-1:0]   wc_wr_vpn,
    output wire [TLB_PPN_WIDTH-1:0]   wc_wr_ppn,
    output wire                       active,
    VX_mem_bus_if              mem_bus_if
);
    localparam PAGE_LOG2   = 12;
    localparam PTE_SIZE    = 4;
    localparam PTE_WIDTH   = PTE_SIZE * 8;
    localparam PTE_SHIFT   = $clog2(PTE_SIZE);
    localparam WORD_SHIFT  = $clog2(DATA_SIZE);
    localparam NUM_PTE     = DATA_SIZE / PTE_SIZE;
    localparam PTE_SEL_W   = ((($clog2(NUM_PTE)) > 0) ? ($clog2(NUM_PTE)) : 1);
    localparam LVL_W       = $clog2(PT_LEVELS);
    typedef enum logic [1:0] {
        STATE_IDLE,
        STATE_REQ,
        STATE_WAIT,
        STATE_RESP
    } state_e;
    state_e state_r;
    reg [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]    id_r;
    reg [TLB_VPN_WIDTH-1:0]    vpn_r;
    reg [LVL_W-1:0]            level_r;
    reg [TLB_PPN_WIDTH-1:0]    base_ppn_r;
    reg [PTE_SEL_W-1:0]        pte_sel_r;
    reg [TLB_PPN_WIDTH-1:0]    result_ppn_r;
    reg [TLB_FLAGS_WIDTH-1:0]  result_flags_r;
    reg [TLB_LEVEL_WIDTH-1:0]  result_level_r;
    reg                        result_fault_r;
    wire [TLB_LEVEL_BITS-1:0] vpn_index = vpn_r[level_r*TLB_LEVEL_BITS +: TLB_LEVEL_BITS];
    wire [PAGE_LOG2-1:0]      page_off  = PAGE_LOG2'(vpn_index) << PTE_SHIFT;
    wire [32-1:0] pte_byte_addr = {base_ppn_r, page_off};
    wire [ADDR_WIDTH-1:0]     pte_word_addr = pte_byte_addr[32-1:WORD_SHIFT];
    wire [PTE_SEL_W-1:0] pte_word_sel;
    wire [PTE_WIDTH-1:0] pte;
    if (NUM_PTE > 1) begin : g_multi_pte
        assign pte_word_sel = pte_byte_addr[WORD_SHIFT-1:PTE_SHIFT];
        assign pte = mem_bus_if.rsp_data.data[pte_sel_r*PTE_WIDTH +: PTE_WIDTH];
    end else begin : g_single_pte
        assign pte_word_sel = '0;
        assign pte = mem_bus_if.rsp_data.data[PTE_WIDTH-1:0];
    end
    wire [TLB_PPN_WIDTH-1:0]   pte_ppn   = pte[10 +: TLB_PPN_WIDTH];
    wire [TLB_FLAGS_WIDTH-1:0] pte_flags = pte[TLB_FLAGS_WIDTH-1:0];
    wire pte_v    = pte_flags[TLB_FLAG_V];
    wire pte_r    = pte_flags[TLB_FLAG_R];
    wire pte_w    = pte_flags[TLB_FLAG_W];
    wire pte_x    = pte_flags[TLB_FLAG_X];
    wire pte_leaf = pte_r | pte_w | pte_x;
    wire pte_bad  = (~pte_v) | (~pte_r & pte_w);
    wire [TLB_VPN_WIDTH-1:0] sp_mask = ({{(TLB_VPN_WIDTH-1){1'b0}}, 1'b1} << (level_r * TLB_LEVEL_BITS)) - 1'b1;
    wire pte_misaligned = (| (pte_ppn & TLB_PPN_WIDTH'(sp_mask)));
    wire at_last_level = (level_r == '0);
    wire walk_fault = pte_bad
                   || (pte_leaf && pte_misaligned)
                   || (~pte_leaf && at_last_level);
    wire walk_done  = walk_fault || pte_leaf;
    wire mem_req_fire = mem_bus_if.req_valid && mem_bus_if.req_ready;
    wire mem_rsp_fire = mem_bus_if.rsp_valid && mem_bus_if.rsp_ready;
    always @(posedge clk) begin
        if (reset) begin
            state_r <= STATE_IDLE;
        end else begin
            case (state_r)
                STATE_IDLE: if (req_valid) begin
                    id_r       <= req_id;
                    vpn_r      <= req_vpn;
                    level_r    <= LVL_W'(req_level);
                    base_ppn_r <= req_base_ppn;
                    state_r    <= STATE_REQ;
                end
                STATE_REQ: if (mem_req_fire) begin
                    pte_sel_r <= pte_word_sel;
                    state_r   <= STATE_WAIT;
                end
                STATE_WAIT: if (mem_rsp_fire) begin
                    if (walk_done) begin
                        result_ppn_r   <= pte_ppn;
                        result_flags_r <= pte_flags;
                        result_level_r <= level_r[TLB_LEVEL_WIDTH-1:0];
                        result_fault_r <= walk_fault;
                        state_r        <= STATE_RESP;
                    end else begin
                        base_ppn_r <= pte_ppn;
                        level_r    <= level_r - LVL_W'(1);
                        state_r    <= STATE_REQ;
                    end
                end
                STATE_RESP: if (rsp_ready) begin
                    state_r <= STATE_IDLE;
                end
                default: state_r <= STATE_IDLE;
            endcase
        end
    end
    assign req_ready = (state_r == STATE_IDLE);
    assign active    = (state_r != STATE_IDLE);
    assign mem_bus_if.req_valid       = (state_r == STATE_REQ);
    assign mem_bus_if.req_data.rw     = 1'b0;
    assign mem_bus_if.req_data.addr   = pte_word_addr;
    assign mem_bus_if.req_data.data   = '0;
    assign mem_bus_if.req_data.byteen = {DATA_SIZE{1'b1}};
    assign mem_bus_if.req_data.attr   = '0;
    assign mem_bus_if.req_data.tag    = MEM_TAG;
    assign mem_bus_if.rsp_ready       = (state_r == STATE_WAIT);
    assign rsp_valid = (state_r == STATE_RESP);
    assign rsp_id    = id_r;
    assign rsp_fault = result_fault_r;
    assign rsp_level = result_level_r;
    assign rsp_ppn   = result_ppn_r;
    assign rsp_flags = result_flags_r;
    assign wc_wr_valid = (state_r == STATE_WAIT) && mem_rsp_fire
                      && ~walk_done && (level_r == LVL_W'(1));
    assign wc_wr_vpn   = vpn_r;
    assign wc_wr_ppn   = pte_ppn;
endmodule
