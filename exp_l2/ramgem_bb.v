// Blackbox stubs for Yosys: GEM's cut_map recognizes these cell types directly.
module \$__RAMGEM_SYNC_ (
    input  [12:0] PORT_R_ADDR,
    input         PORT_R_CLK,
    output [31:0] PORT_R_RD_DATA,
    input  [12:0] PORT_W_ADDR,
    input         PORT_W_CLK,
    input  [31:0] PORT_W_WR_DATA,
    input  [31:0] PORT_W_WR_EN
);
endmodule
