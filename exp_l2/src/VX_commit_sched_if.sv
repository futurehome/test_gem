interface VX_commit_sched_if import VX_gpu_pkg::*; ();
    wire [4-1:0] committed_warps;
    modport master (
        output committed_warps
    );
    modport slave (
        input committed_warps
    );
endinterface
