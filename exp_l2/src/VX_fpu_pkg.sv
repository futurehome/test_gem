package VX_fpu_pkg;
    import VX_gpu_pkg::*;
    typedef struct packed {
        logic is_normal;
        logic is_zero;
        logic is_subnormal;
        logic is_inf;
        logic is_nan;
        logic is_quiet;
        logic is_signaling;
    } fclass_t;
    typedef struct packed {
        logic NV;  
        logic DZ;  
        logic OF;  
        logic UF;  
        logic NX;  
    } fflags_t;
    typedef struct packed { 
        logic [UUID_WIDTH-1:0]           uuid; 
        logic [NW_WIDTH-1:0]             wid; 
        logic [NCTA_WIDTH-1:0]           cta_id; 
        logic [4-1:0]            tmask; 
        logic [(((4 / 4) > 1) ? $clog2(4 / 4) : 1)-1:0] pid; 
        logic                            sop; 
        logic                            eop; 
        logic [PC_BITS-1:0]              PC; 
        logic                            wb; 
        logic [NUM_XREGS-1:0]            wr_xregs; 
        logic [NUM_REGS_BITS-1:0]        rd; 
        logic [BYTESEL_BITS-1:0]         bytesel; 
    } fpu_header_t; 
    typedef struct packed { 
        fpu_header_t              header; 
        logic [INST_OP_BITS-1:0]         op_type; 
        op_args_t                        op_args; 
        logic [4-1:0][32-1:0] rs1_data; 
        logic [4-1:0][32-1:0] rs2_data; 
        logic [4-1:0][32-1:0] rs3_data; 
    } fpu_execute_t; 
    typedef struct packed { 
        fpu_header_t              header; 
        logic [4-1:0][32-1:0] data; 
    } fpu_result_t;
endpackage
