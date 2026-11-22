interface VX_kmu_bus_if import VX_gpu_pkg::*; ();
    logic                   valid;
    logic                   kind;    
    logic                   eop;     
    logic [KMU_DEST_W-1:0]  dest;    
    logic [KMU_DATAW-1:0]   data;    
    logic                   ready;
    modport master (
        output valid,
        output kind,
        output eop,
        output dest,
        output data,
        input  ready
    );
    modport slave (
        input  valid,
        input  kind,
        input  eop,
        input  dest,
        input  data,
        output ready
    );
endinterface
