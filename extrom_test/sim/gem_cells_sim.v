// Behavioral models for the two cells the extrom_test netlist instantiates.
// `$GEM_EXTROM_` is combinational: GEM maps it to a flat ROM word array whose
// contents come from table.bin (word i = table word at address i).
module \$GEM_EXTROM_ (
    input  wire [25:0] ADDR,
    output wire [31:0] RDATA
);
    reg [31:0] rom [0:15];
    integer i;
    initial begin
        for (i = 0; i < 16; i = i + 1)
            rom[i] = 32'h0;
        $readmemh("table.hex", rom);
    end
    assign RDATA = rom[ADDR[3:0]];
endmodule

module DFF (
    input  wire CLK,
    input  wire D,
    output reg  Q
);
    always @(posedge CLK)
        Q <= D;
endmodule
