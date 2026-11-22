module VX_ipdom_stack import VX_gpu_pkg::*; #(
    parameter WIDTH = 1,
    parameter DEPTH = 1,
    parameter ADDRW = (((DEPTH) > 1) ? $clog2(DEPTH) : 1)
) (
    input  wire             clk,
    input  wire             reset,
    input wire [NW_WIDTH-1:0] wid,
    input  wire [WIDTH-1:0] d_val,
    input  wire [ADDRW-1:0] rd_ptr,
    input  wire             push,
    input  wire             pop,
    output wire [WIDTH-1:0] q_val,
    output wire             q_idx,
    output wire [4-1:0][ADDRW-1:0] wr_ptr,
    output wire             empty,
    output wire             full
);
    localparam BRAM_DATAW = 1 + WIDTH;
    localparam BRAM_SIZE  = DEPTH * 4;
    localparam BRAW_ADDRW = (((BRAM_SIZE) > 1) ? $clog2(BRAM_SIZE) : 1);
    wire [4-1:0][ADDRW-1:0] wr_ptr_w;
    wire [4-1:0] empty_w, full_w;
    for (genvar i = 0; i < 4; i++) begin : g_addressing
        reg [ADDRW-1:0] wr_ptr_r;
        reg empty_r, full_r;
        wire push_s = push && (wid == i);
        wire pop_s = pop && (wid == i);
        ;
        ;
        ;
        always @(posedge clk) begin
            if (reset) begin
                wr_ptr_r <= '0;
                empty_r  <= 1;
                full_r   <= 0;
            end else begin
                if (push_s) begin
                    wr_ptr_r <= wr_ptr_r + ADDRW'(1);
                    empty_r  <= 0;
                    full_r   <= (ADDRW'(DEPTH-1) == wr_ptr_r);
                end else if (pop_s) begin
                    wr_ptr_r <= wr_ptr_r - ADDRW'(q_idx);
                    empty_r  <= (rd_ptr == 0) && q_idx;
                    full_r   <= 0;
                end
            end
        end
        assign wr_ptr_w[i] = wr_ptr_r;
        assign empty_w[i]  = empty_r;
        assign full_w[i]   = full_r;
    end
    wire [BRAW_ADDRW-1:0] raddr, waddr;
    if (DEPTH > 1 && 4 > 1) begin : g_DW
        assign waddr = push ? {wr_ptr_w[wid], wid} : {rd_ptr, wid};
        assign raddr = {rd_ptr, wid};
    end else if (DEPTH > 1) begin : g_D
        assign waddr = push ? wr_ptr_w : rd_ptr;
        assign raddr = rd_ptr;
    end else if (4 > 1) begin : g_W
        assign waddr = wid;
        assign raddr = wid;
    end else begin : g_none
        assign waddr = 0;
        assign raddr = 0;
    end
    VX_dp_ram #(
        .DATAW    (BRAM_DATAW),
        .SIZE     (BRAM_SIZE),
        .RDW_MODE ("R"),
        .RADDR_REG(1)
    ) ipdom_store (
        .clk   (clk),
        .reset (reset),
        .read  (pop),
        .write (push || pop),
        .wren  (1'b1),
        .waddr (waddr),
        .raddr (raddr),
        .wdata (push ? {1'b0, d_val} : {1'b1, q_val}),
        .rdata ({q_idx, q_val})
    );
    assign wr_ptr = wr_ptr_w;
    assign empty  = empty_w[wid];
    assign full   = full_w[wid];
endmodule
