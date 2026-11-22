interface VX_dcr_flush_if ();
  wire req;
  wire done;
  modport master (output req, input  done);
  modport slave  (input  req, output done);
endinterface
