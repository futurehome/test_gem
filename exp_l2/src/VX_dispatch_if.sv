interface VX_dispatch_if import VX_gpu_pkg::*; ();
    logic  valid;
    dispatch_t data;
    logic  ready;
    modport master (
        output valid,
        output data,
        input  ready
    );
    modport slave (
        input  valid,
        input  data,
        output ready
    );
endinterface
