interface VX_dcr_csr_if import VX_gpu_pkg::*; ();
    wire                            valid;
    wire [12-1:0]    addr;
    wire [7:0]                      mpm_class;
    wire [VX_DCR_DATA_WIDTH-1:0]    value;
    wire                            ready;
    modport master (
        output valid,
        output addr,
        output mpm_class,
        input  value,
        input  ready
    );
    modport slave (
        input  valid,
        input  addr,
        input  mpm_class,
        output value,
        output ready
    );
endinterface
