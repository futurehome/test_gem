// Reference stimulus for extrom_test_top. Timestamps are the case contract:
//   clk period 10 ns, posedge at 5, 15, 25, ...
//   addr changes at 10*i (falling edge): addr = 0,1,...,15,0
//   rst deasserted at 12 ns
`timescale 1ns/1ps

module tb_extrom;
    reg  clk  = 0;
    reg  rst  = 1;
    reg  [3:0] addr = 0;
    wire [31:0] q, qd;

    extrom_test_top dut (
        .clk(clk), .rst(rst), .addr(addr), .q(q), .qd(qd)
    );

    always #5 clk = ~clk;

    integer i;

    initial begin
        $dumpfile("raw.vcd");
        $dumpvars(1, tb_extrom);

        #10;
        for (i = 1; i < 16; i = i + 1) begin
            addr = i;
            #10;
        end
        addr = 0;
        #15;
        $finish;
    end

    initial #12 rst = 0;
endmodule
