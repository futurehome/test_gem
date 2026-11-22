module rom_probe(input [25:0] addr, output [511:0] data);
  VX_extrom_sim #(.WORDS(512)) rom(.addr(addr), .data(data));
endmodule
