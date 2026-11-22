interface VX_txbar_bus_if import VX_gpu_pkg::*; ();
    logic  valid;
    txbar_t data;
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
