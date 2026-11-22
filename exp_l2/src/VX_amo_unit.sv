module VX_amo_unit import VX_gpu_pkg::*; #(
    parameter NUM_RES_ENTRIES = 4,    
    parameter HOLD_CREDIT_BITS = 6,
    parameter LINE_ADDR_BITS  = 32,
    parameter DATA_WIDTH      = 64,   
    parameter ARITH_WIDTH     = DATA_WIDTH  
) (
    input  wire                          clk,
    input  wire                          reset,
    input  wire                          pipe_stall,
    input  amo_op_e                      compute_op,
    input  wire                          compute_unsigned,
    input  wire [1:0]                    compute_width,
    input  wire [63:0]                   compute_old,
    input  wire [63:0]                   compute_rhs,
    input  wire [63:0]                   compute_cmp,
    output wire [63:0]                   compute_new_word,
    output wire [63:0]                   compute_ret_word,
    input  wire                          res_reserve,     
    input  wire                          res_clear,       
    input  wire                          res_invalidate,  
    input  wire [HART_ID_WIDTH-1:0]      res_hart_id,
    input  wire [LINE_ADDR_BITS-1:0]     res_line_addr,    
    input  wire [LINE_ADDR_BITS-1:0]     res_line_addr_n,  
    output wire                          res_check         
);
    VX_amo_alu #(
        .DATA_WIDTH  (DATA_WIDTH),
        .ARITH_WIDTH (ARITH_WIDTH)
    ) alu (
        .op       (compute_op),
        .is_unsigned (compute_unsigned),
        .width    (compute_width),
        .old_word (compute_old),
        .rhs      (compute_rhs),
        .cmp      (compute_cmp),
        .new_word (compute_new_word),
        .ret_word (compute_ret_word)
    );
    localparam RS_ADDRW    = ((($clog2(NUM_RES_ENTRIES)) > 0) ? ($clog2(NUM_RES_ENTRIES)) : 1);
    localparam RS_DEPTH    = 1 << RS_ADDRW;
    localparam RS_TAG_BITS = LINE_ADDR_BITS - RS_ADDRW;    
    localparam RS_DATA_W   = HART_ID_WIDTH + RS_TAG_BITS;   
    wire en = ~pipe_stall;
    wire [RS_ADDRW-1:0]    rs_idx   = res_line_addr  [RS_ADDRW-1:0];
    wire [RS_ADDRW-1:0]    rs_idx_n = res_line_addr_n[RS_ADDRW-1:0];
    wire [RS_TAG_BITS-1:0] rs_tag   = res_line_addr[LINE_ADDR_BITS-1:RS_ADDRW];
    wire                 rs_we;
    wire [RS_DATA_W-1:0] rs_wdata = {res_hart_id, rs_tag};
    wire [RS_DATA_W-1:0] rs_rdata;
    VX_dp_ram #(
        .DATAW    (RS_DATA_W),
        .SIZE     (RS_DEPTH),
        .OUT_REG  (1),
        .RDW_MODE ("R")
    ) rs_store (
        .clk   (clk),
        .reset (reset),
        .read  (en),
        .write (rs_we),
        .wren  (1'b1),
        .waddr (rs_idx),
        .raddr (rs_idx_n),
        .wdata (rs_wdata),
        .rdata (rs_rdata)
    );
    wire                 rdw_set = rs_we && (rs_idx == rs_idx_n);
    reg                  rdw_valid_r;
    reg [RS_DATA_W-1:0]  rdw_data_r;
    always @(posedge clk) begin
        if (reset) begin
            rdw_valid_r <= 1'b0;
        end else if (en) begin
            rdw_valid_r <= rdw_set;
            rdw_data_r  <= rs_wdata;
        end
    end
    wire [RS_DATA_W-1:0] rs_data = rdw_valid_r ? rdw_data_r : rs_rdata;
    reg  [RS_DEPTH-1:0]      rs_valid;
    wire                     e_valid = rs_valid[rs_idx];
    wire [HART_ID_WIDTH-1:0] e_hart  = rs_data[RS_TAG_BITS +: HART_ID_WIDTH];
    wire [RS_TAG_BITS-1:0]   e_tag   = rs_data[RS_TAG_BITS-1:0];
    wire line_match = e_valid && (e_tag == rs_tag);             
    wire own_match  = line_match && (e_hart == res_hart_id);    
    assign res_check = own_match;
    localparam [HOLD_CREDIT_BITS-1:0] HOLD_CREDITS = {HOLD_CREDIT_BITS{1'b1}};
    reg [RS_DEPTH-1:0][HOLD_CREDIT_BITS-1:0] rs_hold_r;
    wire hold_lapsed = (rs_hold_r[rs_idx] == '0);
    wire res_held = res_reserve && en && line_match && ~own_match && ~hold_lapsed;
    assign rs_we = res_reserve && en && ~res_held;
    wire   rs_clr = en && ((res_invalidate && line_match)       
                        || (res_clear && own_match));           
    always @(posedge clk) begin
        if (reset) begin
            rs_valid <= '0;
            rs_hold_r <= '0;
        end else begin
            if (rs_we) begin
                rs_valid[rs_idx] <= 1'b1;
                rs_hold_r[rs_idx] <= HOLD_CREDITS;
            end else if (rs_clr) begin
                rs_valid[rs_idx] <= 1'b0;
                rs_hold_r[rs_idx] <= '0;
            end else if (res_held) begin
                rs_hold_r[rs_idx] <= rs_hold_r[rs_idx] - HOLD_CREDIT_BITS'(1);
            end
        end
    end
endmodule
