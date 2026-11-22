interface VX_mmu_fault_if #(
    parameter VA_WIDTH = 32
) ();
    logic                valid;
    logic [VA_WIDTH-1:0] va;
    logic [1:0]          access;
    logic                amo;
    modport master (
        output valid,
        output va,
        output access,
        output amo
    );
    modport slave (
        input  valid,
        input  va,
        input  access,
        input  amo
    );
endinterface
