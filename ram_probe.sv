// Latency probe for GEM's RAM primitive (simulation model).
module ram_probe (
    input  wire        clk,
    input  wire [12:0] raddr,
    output wire [31:0] rdata,
    input  wire        wr_en,
    input  wire [12:0] waddr,
    input  wire [31:0] wdata,
    input  wire [31:0] wbe
);
    \$__RAMGEM_SYNC_ ram (
        .PORT_R_ADDR    (raddr),
        .PORT_R_CLK     (clk),
        .PORT_R_RD_DATA (rdata),
        .PORT_W_ADDR    (waddr),
        .PORT_W_CLK     (clk),
        .PORT_W_WR_DATA (wdata),
        .PORT_W_WR_EN   (wbe)
    );
endmodule
