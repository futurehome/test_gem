interface VX_writeback_if import VX_gpu_pkg::*; ();
    logic  valid;
    writeback_t data;
    modport master (
        output valid,
        output data
    );
    modport slave (
        input valid,
        input data
    );
endinterface
