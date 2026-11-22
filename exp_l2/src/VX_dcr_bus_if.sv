interface VX_dcr_bus_if import VX_gpu_pkg::*; ();
    wire       req_valid;
    dcr_req_t  req_data;
    wire       rsp_valid;
    dcr_rsp_t  rsp_data;
    modport master (
        output req_valid,
        output req_data,
        input  rsp_valid,
        input  rsp_data
    );
    modport slave (
        input  req_valid,
        input  req_data,
        output rsp_valid,
        output rsp_data
    );
endinterface
