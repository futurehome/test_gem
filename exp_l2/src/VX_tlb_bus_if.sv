interface VX_tlb_bus_if import VX_tlb_pkg::*; #(
    parameter ID_WIDTH = 4
) ();
    typedef struct packed {
        logic [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   id;
        tlb_access_e                access;
        logic                       amo;
        logic [TLB_VPN_WIDTH-1:0]   vpn;
    } req_data_t;
    typedef struct packed {
        logic [(((ID_WIDTH) > 0) ? (ID_WIDTH) : 1)-1:0]   id;
        logic                       fault;
        logic [TLB_LEVEL_WIDTH-1:0] level;
        logic [TLB_PPN_WIDTH-1:0]   ppn;
        logic [TLB_FLAGS_WIDTH-1:0] flags;
    } rsp_data_t;
    logic      req_valid;
    req_data_t req_data;
    logic      req_ready;
    logic      rsp_valid;
    rsp_data_t rsp_data;
    logic      rsp_ready;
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
