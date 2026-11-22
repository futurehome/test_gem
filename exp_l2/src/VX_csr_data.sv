module VX_csr_data
import VX_gpu_pkg::*;
import VX_fpu_pkg::*;
#(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire                          clk,
    input wire                          reset,
    VX_fpu_csr_if                 fpu_csr_if [1],
    VX_sched_csr_if               sched_csr_if,
    input wire                          req_fire,
    input wire [UUID_WIDTH-1:0]         req_uuid,
    input wire [NW_WIDTH-1:0]           req_wid,
    input wire [NCTA_WIDTH-1:0]         req_cta_id,
    input wire [12-1:0]  req_addr,
    input wire [INST_SFU_BITS-1:0]      req_op,
    input wire [32-1:0]       req_src,
    output wire [32-1:0]      read_data,
    input wire [7:0]                    dcr_mpm_class,
    input wire [12-1:0]  dcr_addr,
    output wire [32-1:0]      dcr_data
);
    wire [32-1:0] __cta_param = sched_csr_if.cta_csrs.param;
    localparam LIVE_CYCLE       = 0;
    localparam LIVE_CYCLE_H     = 1;
    localparam LIVE_INSTRET     = 2;
    localparam LIVE_INSTRET_H   = 3;
    localparam LIVE_THREADS     = 4;
    localparam LIVE_WARPS       = 5;
    localparam LIVE_FFLAGS      = 6;
    localparam LIVE_FRM         = 7;
    localparam LIVE_FCSR        = 8;
    localparam LIVE_CTA_RANK    = 9;
    localparam LIVE_CTA_SIZE    = 10;
    localparam LIVE_BLOCK_ID    = 11;  
    localparam LIVE_BLOCK_DIM   = 14;  
    localparam LIVE_GRID_DIM    = 17;  
    localparam LIVE_LMEM_ADDR   = 20;
    localparam LIVE_CLUSTER     = 21;
    localparam LIVE_ENTRY       = 22;
    localparam NUM_LIVE         = 23;
    localparam WR_MSCRATCH      = 0;
    localparam WR_SATP          = 1;
    localparam WR_FFLAGS        = 2;
    localparam WR_FRM           = 3;
    localparam WR_FCSR          = 4;
    localparam WR_TRAP          = 5;
    localparam NUM_WR           = WR_TRAP + NUM_TRAP_CSRS;
    function automatic logic [32-1:0] csr_rmw(
        input logic [INST_SFU_BITS-1:0] op,
        input logic [32-1:0]  value,
        input logic [32-1:0]  src
    );
        case (op)
            INST_SFU_CSRRW: csr_rmw = src;
            INST_SFU_CSRRS: csr_rmw = value | src;
            default:        csr_rmw = value & ~src;  
        endcase
    endfunction
    assign sched_csr_if.csr_rd_wid    = req_wid;
    assign sched_csr_if.csr_rd_cta_id = req_cta_id;
    reg [32-1:0] stable_w;
    reg [NUM_LIVE-1:0]     live_sel_w;
    reg [NUM_WR-1:0]       wr_sel_w;
    always @(*) begin
        stable_w   = '0;
        live_sel_w = '0;
        wr_sel_w   = '0;
        case (req_addr)
            12'hF11  : stable_w = 32'(0);
            12'hF12    : stable_w = 32'(0);
            12'hF13     : stable_w = 32'(0);
            12'h301       : stable_w = 32'({2'($clog2(32/16)), 30'(9441568)});
            12'h001     : begin live_sel_w[LIVE_FFLAGS] = 1; wr_sel_w[WR_FFLAGS] = 1; end
            12'h002        : begin live_sel_w[LIVE_FRM]    = 1; wr_sel_w[WR_FRM]    = 1; end
            12'h003       : begin live_sel_w[LIVE_FCSR]   = 1; wr_sel_w[WR_FCSR]   = 1; end
            12'h340   : begin stable_w = 32'(sched_csr_if.mscratch); wr_sel_w[WR_MSCRATCH] = 1; end
            12'hCD0          : stable_w = 32'(sched_csr_if.cta_csrs.cta_id);
            12'hCD1        : live_sel_w[LIVE_CTA_RANK] = 1;
            12'hCD2        : live_sel_w[LIVE_CTA_SIZE] = 1;
            12'hCD6  : live_sel_w[LIVE_BLOCK_ID + 0] = 1;
            12'hCD7  : live_sel_w[LIVE_BLOCK_ID + 1] = 1;
            12'hCD8  : live_sel_w[LIVE_BLOCK_ID + 2] = 1;
            12'hCD9 : live_sel_w[LIVE_BLOCK_DIM + 0] = 1;
            12'hCDA : live_sel_w[LIVE_BLOCK_DIM + 1] = 1;
            12'hCDB : live_sel_w[LIVE_BLOCK_DIM + 2] = 1;
            12'hCDC  : live_sel_w[LIVE_GRID_DIM + 0] = 1;
            12'hCDD  : live_sel_w[LIVE_GRID_DIM + 1] = 1;
            12'hCDE  : live_sel_w[LIVE_GRID_DIM + 2] = 1;
            12'hCDF   : live_sel_w[LIVE_LMEM_ADDR] = 1;
            12'hCE0: live_sel_w[LIVE_CLUSTER] = 1;
            12'hCE1       : live_sel_w[LIVE_ENTRY] = 1;
            12'hCC1    : stable_w = 32'(req_wid);
            12'hCC2    : stable_w = 32'(CORE_ID);
            12'hCC4: live_sel_w[LIVE_THREADS] = 1;
            12'hCC3: live_sel_w[LIVE_WARPS] = 1;
            12'hFC0: stable_w = 32'(4);
            12'hFC1  : stable_w = 32'(4);
            12'hFC2  : stable_w = 32'(1 * 1);
            12'hFC3: stable_w = 32'(32'hFFFF0000);
            12'hFC4: stable_w = 32'(8);
            12'hB00     : live_sel_w[LIVE_CYCLE] = 1;
            12'hB02   : live_sel_w[LIVE_INSTRET] = 1;
            12'hB00 + 12'h80   : live_sel_w[LIVE_CYCLE_H] = 1;
            12'hB02 + 12'h80 : live_sel_w[LIVE_INSTRET_H] = 1;
            12'h300 : begin stable_w = sched_csr_if.csr_mstatus; wr_sel_w[WR_TRAP + 0] = 1; end
            12'h305   : begin stable_w = sched_csr_if.csr_mtvec;   wr_sel_w[WR_TRAP + 1] = 1; end
            12'h341    : begin stable_w = sched_csr_if.csr_mepc;    wr_sel_w[WR_TRAP + 2] = 1; end
            12'h342  : begin stable_w = sched_csr_if.csr_mcause;  wr_sel_w[WR_TRAP + 3] = 1; end
            12'h343   : begin stable_w = sched_csr_if.csr_mtval;   wr_sel_w[WR_TRAP + 4] = 1; end
            default:;
        endcase
    end
    wire wr_enable_w = (req_op == INST_SFU_CSRRW) || (| req_src);
    wire [32-1:0] wr_data_w = csr_rmw(req_op, stable_w, req_src);
    reg [32-1:0] stable_r, wr_data_r;
    reg [NUM_LIVE-1:0]     live_sel_r;
    reg [NUM_WR-1:0]       wr_sel_r;
    reg                    wr_enable_r;
    always @(posedge clk) begin
        stable_r    <= stable_w;
        live_sel_r  <= live_sel_w;
        wr_sel_r    <= wr_sel_w;
        wr_enable_r <= wr_enable_w;
        wr_data_r   <= wr_data_w;
    end
    reg [4-1:0][INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:0] fcsr, fcsr_n;
    wire [INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:0] req_fcsr = fcsr[req_wid];
    wire [NUM_LIVE-1:0][32-1:0] live_src;
    assign live_src[LIVE_CYCLE]     = sched_csr_if.cycles[31:0];
    assign live_src[LIVE_CYCLE_H]   = 32'(sched_csr_if.cycles[PERF_CTR_BITS-1:32]);
    assign live_src[LIVE_INSTRET]   = sched_csr_if.instret[31:0];
    assign live_src[LIVE_INSTRET_H] = 32'(sched_csr_if.instret[PERF_CTR_BITS-1:32]);
    assign live_src[LIVE_THREADS]   = 32'(sched_csr_if.thread_masks[req_wid]);
    assign live_src[LIVE_WARPS]     = 32'(sched_csr_if.active_warps);
    assign live_src[LIVE_FFLAGS]    = 32'(req_fcsr[$bits(VX_fpu_pkg::fflags_t)-1:0]);
    assign live_src[LIVE_FRM]       = 32'(req_fcsr[INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:$bits(VX_fpu_pkg::fflags_t)]);
    assign live_src[LIVE_FCSR]      = 32'(req_fcsr);
    assign live_src[LIVE_CTA_RANK]  = 32'(sched_csr_if.cta_csrs.cta_rank);
    assign live_src[LIVE_CTA_SIZE]  = 32'(sched_csr_if.cta_csrs.cta_size);
    for (genvar i = 0; i < 3; ++i) begin : g_cta_dims
        assign live_src[LIVE_BLOCK_ID + i]  = 32'(sched_csr_if.cta_csrs.block_idx[i]);
        assign live_src[LIVE_BLOCK_DIM + i] = 32'(sched_csr_if.cta_csrs.block_dim[i]);
        assign live_src[LIVE_GRID_DIM + i]  = 32'(sched_csr_if.cta_csrs.grid_dim[i]);
    end
    assign live_src[LIVE_LMEM_ADDR] = 32'(sched_csr_if.cta_csrs.lmem_addr);
    assign live_src[LIVE_CLUSTER]   = 32'(sched_csr_if.cta_csrs.cluster_size);
    assign live_src[LIVE_ENTRY]     = 32'(to_fullPC(sched_csr_if.cta_csrs.entry));
    reg [32-1:0] live_data;
    always @(*) begin
        live_data = '0;
        for (integer i = 0; i < NUM_LIVE; ++i) begin
            live_data |= live_sel_r[i] ? live_src[i] : '0;
        end
    end
    assign read_data = stable_r | live_data;
    wire                   write_fire = req_fire && wr_enable_r;
    wire [NUM_WR-1:0]      write_sel  = {NUM_WR{write_fire}} & wr_sel_r;
    assign sched_csr_if.csr_wr_valid      = write_sel[WR_MSCRATCH];
    assign sched_csr_if.csr_wr_wid        = req_wid;
    assign sched_csr_if.csr_wr_data       = 32'(wr_data_r);
    assign sched_csr_if.trap_csr_wr_valid = write_sel[WR_TRAP +: NUM_TRAP_CSRS];
    assign sched_csr_if.trap_csr_wr_data  = wr_data_r;
    wire [INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:0] fcsr_wr_data =
        (INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t))'(csr_rmw(req_op, live_data, req_src));
    wire [1-1:0]              fpu_write_enable;
    wire [1-1:0][NW_WIDTH-1:0] fpu_write_wid;
    fflags_t [1-1:0]          fpu_write_fflags;
    for (genvar i = 0; i < 1; ++i) begin : g_fpu_write
        assign fpu_write_enable[i] = fpu_csr_if[i].write_enable;
        assign fpu_write_wid[i]    = fpu_csr_if[i].write_wid;
        assign fpu_write_fflags[i] = fpu_csr_if[i].write_fflags;
    end
    always @(*) begin
        fcsr_n = fcsr;
        for (integer i = 0; i < 1; ++i) begin
            if (fpu_write_enable[i]) begin
                fcsr_n[fpu_write_wid[i]][$bits(VX_fpu_pkg::fflags_t)-1:0] = fcsr[fpu_write_wid[i]][$bits(VX_fpu_pkg::fflags_t)-1:0]
                                                             | fpu_write_fflags[i];
            end
        end
        if (write_sel[WR_FFLAGS]) begin
            fcsr_n[req_wid][$bits(VX_fpu_pkg::fflags_t)-1:0] = fcsr_wr_data[$bits(VX_fpu_pkg::fflags_t)-1:0];
        end
        if (write_sel[WR_FRM]) begin
            fcsr_n[req_wid][INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:$bits(VX_fpu_pkg::fflags_t)] = fcsr_wr_data[INST_FRM_BITS-1:0];
        end
        if (write_sel[WR_FCSR]) begin
            fcsr_n[req_wid] = fcsr_wr_data;
        end
    end
    for (genvar i = 0; i < 1; ++i) begin : g_fpu_csr_read_frm
        assign fpu_csr_if[i].read_frm = fcsr[fpu_csr_if[i].read_wid][INST_FRM_BITS+$bits(VX_fpu_pkg::fflags_t)-1:$bits(VX_fpu_pkg::fflags_t)];
    end
    always @(posedge clk) begin
        if (reset) begin
            fcsr <= '0;
        end else begin
            fcsr <= fcsr_n;
        end
    end
    always @(posedge clk) begin
        if (write_fire) begin
            case (req_addr)
                12'h001,
                12'h002,
                12'h003,
                12'h180,
                12'h300,
                12'h744,
                12'h302,
                12'h303,
                12'h304,
                12'h305,
                12'h341,
                12'h342,
                12'h343,
                12'h3A0,
                12'h3B0,
                12'h340:;
                default: begin
                    ;
                end
            endcase
        end
    end
    reg [32-1:0] dcr_data_w;
    always @(*) begin
        dcr_data_w = '0;
        case (dcr_addr)
        12'hB00 : dcr_data_w = sched_csr_if.cycles[31:0]; 
        12'hB00+12'h80 : dcr_data_w = 32'(sched_csr_if.cycles[$bits(sched_csr_if.cycles)-1:32]);
        12'hB02 : dcr_data_w = sched_csr_if.instret[31:0]; 
        12'hB02+12'h80 : dcr_data_w = 32'(sched_csr_if.instret[$bits(sched_csr_if.instret)-1:32]);
            default: begin
            end
        endcase
    end
    assign dcr_data = dcr_data_w;
endmodule
