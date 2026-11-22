interface VX_lsu_sched_if import VX_gpu_pkg::*; ();
    logic           req_valid;
    lsu_req_data_t  req_data;
    logic           req_ready;
    logic           rsp_valid;
    lsu_rsp_data_t  rsp_data;
    logic           rsp_ready;
    modport master (
        output req_valid,
        output req_data,
        input  req_ready,
        input  rsp_valid,
        input  rsp_data,
        output rsp_ready
    );
    modport slave (
        input  req_valid,
        input  req_data,
        output req_ready,
        output rsp_valid,
        output rsp_data,
        input  rsp_ready
    );
endinterface
