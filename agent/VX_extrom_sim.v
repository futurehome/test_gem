// Simulation model for GEM's external read-only table.
//
// 512-bit wide, word-addressed (one word = one 64-byte sector), initialized
// from a hex file. In synthesis (GEM) this module is replaced by 16
// $GEM_EXTROM_ instances inside the agent, so this file is never synthesized.
`timescale 1ns/1ps
module VX_extrom_sim #(
    parameter WORDS = 512
) (
    input  wire [25:0]  addr,   // sector / word index
    output wire [511:0] data
);
    reg [511:0] mem [0:WORDS-1];
    // Simulation-only path. Synthesis uses $GEM_EXTROM_ instead.
    initial $readmemh("/home/eda/proj/test_gem/agent/extrom.hex", mem);
    assign data = (addr < WORDS) ? mem[addr] : 512'd0;
endmodule
