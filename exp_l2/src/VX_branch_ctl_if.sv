interface VX_branch_ctl_if import VX_gpu_pkg::*; ();
    wire                valid;
    wire [NW_WIDTH-1:0] wid;
    wire                taken;
    wire [PC_BITS-1:0]  dest;
    wire                is_trap;
    wire                is_mret;
    wire [3:0]          trap_cause;
    modport master (
        output valid,
        output wid,
        output taken,
        output dest,
        output is_trap,
        output is_mret,
        output trap_cause
    );
    modport slave (
        input valid,
        input wid,
        input taken,
        input dest,
        input is_trap,
        input is_mret,
        input trap_cause
    );
endinterface
