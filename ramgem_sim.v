// Simulation-only behavioral model of GEM's virtual SRAM primitive.
// (Yosys/DC treat the cell as a blackbox / unresolved reference.)
module \$__RAMGEM_SYNC_ (
    input  wire [12:0] PORT_R_ADDR,
    input  wire        PORT_R_CLK,
    output reg  [31:0] PORT_R_RD_DATA,
    input  wire [12:0] PORT_W_ADDR,
    input  wire        PORT_W_CLK,
    input  wire [31:0] PORT_W_WR_DATA,
    input  wire [31:0] PORT_W_WR_EN
);
    reg [31:0] mem [0:8191];

    integer i;
    always @(posedge PORT_R_CLK)
        PORT_R_RD_DATA <= mem[PORT_R_ADDR];

    always @(posedge PORT_W_CLK) begin
        for (i = 0; i < 32; i = i + 1) begin
            if (PORT_W_WR_EN[i])
                mem[PORT_W_ADDR][i] <= PORT_W_WR_DATA[i];
        end
    end
endmodule
