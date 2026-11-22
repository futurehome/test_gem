interface VX_operands_if import VX_gpu_pkg::*; ();
    logic  valid;
    operands_t data;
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
