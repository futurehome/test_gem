interface VX_issue_sched_if import VX_gpu_pkg::*; ();
    wire                    valid;
    wire [ISSUE_WIS_W-1:0]  wis;
    modport master (
        output valid,
        output wis
    );
    modport slave (
        input valid,
        input wis
    );
endinterface
