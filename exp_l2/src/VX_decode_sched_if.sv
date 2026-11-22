interface VX_decode_sched_if import VX_gpu_pkg::*; ();
    wire                valid;
    wire                unlock;
    wire [NW_WIDTH-1:0] wid;
    modport master (
        output valid,
        output unlock,
        output wid
    );
    modport slave (
        input valid,
        input unlock,
        input wid
    );
endinterface
