package VX_gpu_pkg;
    localparam NC_BITS = $clog2(1);
    localparam NW_BITS = $clog2(4);
    localparam NT_BITS = $clog2(4);
    localparam NB_BITS = $clog2(8);
    localparam NC_WIDTH = (((NC_BITS) > 0) ? (NC_BITS) : 1);
    localparam NW_WIDTH = (((NW_BITS) > 0) ? (NW_BITS) : 1);
    localparam NT_WIDTH = (((NT_BITS) > 0) ? (NT_BITS) : 1);
    localparam NB_WIDTH = (((NB_BITS) > 0) ? (NB_BITS) : 1);
    localparam NUM_CTA_MAX = 4;
    localparam NCTA_BITS  = $clog2(NUM_CTA_MAX);
    localparam NCTA_WIDTH = (((NCTA_BITS) > 0) ? (NCTA_BITS) : 1);
    localparam XLENB    = 32 / 8;
    localparam XLENB_W  = $clog2(XLENB);
    localparam BYTESEL_BITS = (XLENB_W + XLENB_W);
    localparam [BYTESEL_BITS-1:0] BYTESEL_DEFAULT = {XLENB_W'(XLENB-1), XLENB_W'(0)};
    localparam RV_REGS = 32;
    localparam RV_REGS_BITS = 5;
    localparam RV_RD  = 0;
    localparam RV_RS1 = 1;
    localparam RV_RS2 = 2;
    localparam RV_RS3 = 3;
    localparam REG_TYPE_I = 0;
    localparam REG_TYPE_F = 1;
    localparam REG_TYPES = 1 + 1;
    localparam NUM_REGS = (REG_TYPES * RV_REGS);
    localparam REG_TYPE_BITS = (((REG_TYPES) > 1) ? $clog2(REG_TYPES) : 1);
    localparam NUM_REGS_BITS = $clog2(NUM_REGS);
    localparam XREG_0      = 0;
    localparam XREG_1      = 1;
    localparam NUM_XREGS   = 2;
    localparam DV_STACK_SIZE = (((4-1) > 0) ? (4-1) : 1);
    localparam DV_STACK_SIZEW = (((DV_STACK_SIZE) > 1) ? $clog2(DV_STACK_SIZE) : 1);
    localparam PERF_CTR_BITS = 44;
    localparam SIMD_COUNT = 4 / 4;
    localparam SIMD_IDX_BITS = $clog2(SIMD_COUNT);
    localparam SIMD_IDX_W = (((SIMD_IDX_BITS) > 0) ? (SIMD_IDX_BITS) : 1);
    localparam NUM_OPCS_BITS = $clog2(1);
    localparam NUM_OPCS_W = (((NUM_OPCS_BITS) > 0) ? (NUM_OPCS_BITS) : 1);
    localparam BAR_ADDR_BITS = NW_BITS + NB_BITS;
    localparam BAR_ADDR_W = (((BAR_ADDR_BITS) > 0) ? (BAR_ADDR_BITS) : 1);
    localparam BAR_ID_SHIFT = 8;
    localparam BAR_SIZE_W = ((((((NW_WIDTH) > (NC_WIDTH)) ? (NW_WIDTH) : (NC_WIDTH))) > ($clog2(32))) ? ((((NW_WIDTH) > (NC_WIDTH)) ? (NW_WIDTH) : (NC_WIDTH))) : ($clog2(32)));
    localparam UOP_PACKLD = 0;
    localparam UOP_TCU = UOP_PACKLD + 1;
    localparam UOP_GFX = UOP_TCU + 0;
    localparam UOP_MAX = UOP_GFX + 0;
    localparam UOP_CTR_W = 8;
    localparam CTA_TID_WIDTH = (((NW_BITS + NT_BITS) > 0) ? (NW_BITS + NT_BITS) : 1);
    localparam UUID_WIDTH = 1;
    localparam PC_BITS = (32-2);
    function automatic logic [32-1:0] to_fullPC(input logic[PC_BITS-1:0] pc);
        to_fullPC = 32'({pc, 2'b0});
    endfunction
    function automatic logic [PC_BITS-1:0] from_fullPC(input logic[32-1:0] pc);
        from_fullPC = PC_BITS'(pc >> 2);
    endfunction
    localparam NUM_SRC_OPDS = 3;
    localparam SRC_OPD_BITS = $clog2(NUM_SRC_OPDS);
    localparam SRC_OPD_WIDTH = (((SRC_OPD_BITS) > 0) ? (SRC_OPD_BITS) : 1);
    localparam NUM_SOCKETS = (((1 / 1) > 0) ? (1 / 1) : 1);
    localparam NUM_STACKS = 1 * NUM_SOCKETS * 1 * 4 * 4;
    localparam [32-1:0] STACK_WINDOW_TOP    = 32'(32'hFFFF0000);
    localparam [32-1:0] STACK_WINDOW_SPAN   = 32'(NUM_STACKS) << 13;
    localparam [32-1:0] STACK_WINDOW_BOTTOM = STACK_WINDOW_TOP - STACK_WINDOW_SPAN;
    localparam HART_ID_BITS = NC_BITS + NW_BITS + NT_BITS;
    localparam HART_ID_WIDTH = (((HART_ID_BITS) > 0) ? (HART_ID_BITS) : 1);
    typedef enum logic [3:0] {
        AMO_OP_LR    = 4'h0,
        AMO_OP_SC    = 4'h1,
        AMO_OP_ADD   = 4'h2,
        AMO_OP_SWAP  = 4'h3,
        AMO_OP_XOR   = 4'h4,
        AMO_OP_OR    = 4'h5,
        AMO_OP_AND   = 4'h6,
        AMO_OP_MIN   = 4'h7,
        AMO_OP_MAX   = 4'h8,
        AMO_OP_CAS   = 4'h9
    } amo_op_e;
    typedef struct packed {
        logic [HART_ID_WIDTH-1:0]   hart_id;
        logic                        amo_unsigned;
        amo_op_e                     amo_op;
        logic                        amo_valid;
    } amo_req_t;
    localparam AMO_REQ_BITS = $bits(amo_req_t);
    typedef struct packed {
        amo_req_t                    amo;            
        logic                        is_addr_om;     
        logic                        is_addr_local;  
        logic                        is_addr_io;     
        logic                        is_flush;       
    } mem_bus_attr_t;
    localparam MEM_ATTR_FLUSH_OFFS  = 0;
    localparam MEM_ATTR_IO_OFFS     = 1;
    localparam MEM_ATTR_LOCAL_OFFS  = 2;
    localparam MEM_ATTR_OM_OFFS     = 3;
    localparam MEM_ATTR_AMO_OFFS    = 4;
    localparam MEM_ATTR_WIDTH = $bits(mem_bus_attr_t);
    localparam VX_DCR_ADDR_WIDTH = 12;
    localparam VX_DCR_DATA_WIDTH = 32;
    localparam STALL_TIMEOUT = 200000;
    localparam EX_ALU = 0;
    localparam EX_LSU = 1;
    localparam EX_SFU = 2;
    localparam EX_FPU = (EX_SFU + 1);
    localparam EX_TCU = (EX_FPU + 0);
    localparam NUM_EX_UNITS = EX_TCU + 1;
    localparam EX_BITS = $clog2(NUM_EX_UNITS);
    localparam EX_WIDTH = (((EX_BITS) > 0) ? (EX_BITS) : 1);
    localparam SFU_BITS = $clog2(2);
    localparam SFU_WIDTH = (((SFU_BITS) > 0) ? (SFU_BITS) : 1);
    localparam SFU_CSRS = 0;
    localparam SFU_WCTL = 1;
    localparam NUM_SFU_UNITS = (2);
    localparam INST_LUI =        7'b0110111;
    localparam INST_AUIPC =      7'b0010111;
    localparam INST_JAL =        7'b1101111;
    localparam INST_JALR =       7'b1100111;
    localparam INST_B =          7'b1100011;  
    localparam INST_L =          7'b0000011;  
    localparam INST_S =          7'b0100011;  
    localparam INST_I =          7'b0010011;  
    localparam INST_R =          7'b0110011;  
    localparam INST_V =          7'b1010111;  
    localparam INST_FENCE =      7'b0001111;  
    localparam INST_AMO =        7'b0101111;  
    localparam INST_SYS =        7'b1110011;  
    localparam INST_I_W =        7'b0011011;  
    localparam INST_R_W =        7'b0111011;  
    localparam INST_FL =         7'b0000111;  
    localparam INST_FS =         7'b0100111;  
    localparam INST_FMADD =      7'b1000011;
    localparam INST_FMSUB =      7'b1000111;
    localparam INST_FNMSUB =     7'b1001011;
    localparam INST_FNMADD =     7'b1001111;
    localparam INST_FCI =        7'b1010011;  
    localparam INST_EXT1 =       7'b0001011;  
    localparam INST_EXT2 =       7'b0101011;  
    localparam INST_EXT3 =       7'b1011011;  
    localparam INST_EXT4 =       7'b1111011;  
    localparam INST_R_F7_MUL =   7'b0000001;
    localparam INST_R_F7_ZICOND= 7'b0000111;
    localparam INST_FRM_RNE =    3'b000;   
    localparam INST_FRM_RTZ =    3'b001;   
    localparam INST_FRM_RDN =    3'b010;   
    localparam INST_FRM_RUP =    3'b011;   
    localparam INST_FRM_RMM =    3'b100;   
    localparam INST_FRM_DYN =    3'b111;   
    localparam INST_FRM_BITS =   3;
    localparam INST_OP_BITS =    4;
    localparam INST_FMT_BITS =   2;
    localparam INST_ALU_ADD =    4'b0000;
    localparam INST_ALU_LUI =    4'b0010;
    localparam INST_ALU_AUIPC =  4'b0011;
    localparam INST_ALU_SLTU =   4'b0100;
    localparam INST_ALU_SLT =    4'b0101;
    localparam INST_ALU_SUB =    4'b0111;
    localparam INST_ALU_SRL =    4'b1000;
    localparam INST_ALU_SRA =    4'b1001;
    localparam INST_ALU_CZEQ =   4'b1010;
    localparam INST_ALU_CZNE =   4'b1011;
    localparam INST_ALU_AND =    4'b1100;
    localparam INST_ALU_OR =     4'b1101;
    localparam INST_ALU_XOR =    4'b1110;
    localparam INST_ALU_SLL =    4'b1111;
    localparam INST_ALU_BITS =   4;
    localparam ALU_TYPE_BITS =   2;
    localparam ALU_TYPE_ARITH =  0;
    localparam ALU_TYPE_BRANCH = 1;
    localparam ALU_TYPE_MULDIV = 2;
    localparam ALU_TYPE_OTHER =  3;
    function automatic logic [1:0] inst_alu_class(input logic [INST_ALU_BITS-1:0] op);
        return op[3:2];
    endfunction
    function automatic logic inst_alu_signed(input logic [INST_ALU_BITS-1:0] op);
        return op[0];
    endfunction
    function automatic logic inst_alu_is_sub(input logic [INST_ALU_BITS-1:0] op);
        return op[1];
    endfunction
    function automatic logic inst_alu_is_czero(input logic [INST_ALU_BITS-1:0] op);
        return (op[3:1] == 3'b101);
    endfunction
    localparam INST_BR_BEQ =     4'b0000;
    localparam INST_BR_BNE =     4'b0010;
    localparam INST_BR_BLTU =    4'b0100;
    localparam INST_BR_BGEU =    4'b0110;
    localparam INST_BR_BLT =     4'b0101;
    localparam INST_BR_BGE =     4'b0111;
    localparam INST_BR_JAL =     4'b1000;
    localparam INST_BR_JALR =    4'b1001;
    localparam INST_BR_ECALL =   4'b1010;
    localparam INST_BR_EBREAK =  4'b1011;
    localparam INST_BR_URET =    4'b1100;
    localparam INST_BR_SRET =    4'b1101;
    localparam INST_BR_MRET =    4'b1110;
    localparam INST_BR_OTHER =   4'b1111;
    localparam INST_BR_BITS =    4;
    function automatic logic [1:0] inst_br_class(input logic [INST_BR_BITS-1:0] op);
        return {1'b0, ~op[3]};
    endfunction
    function automatic logic inst_br_is_neg(input logic [INST_BR_BITS-1:0] op);
        return op[1];
    endfunction
    function automatic logic inst_br_is_less(input logic [INST_BR_BITS-1:0] op);
        return op[2];
    endfunction
    function automatic logic inst_br_is_static(input logic [INST_BR_BITS-1:0] op);
        return op[3];
    endfunction
    localparam INST_VOTE_ALL =   2'b00;
    localparam INST_VOTE_ANY =   2'b01;
    localparam INST_VOTE_UNI =   2'b10;
    localparam INST_VOTE_BAL =   2'b11;
    localparam INST_SHFL_UP =    2'b00;
    localparam INST_SHFL_DOWN =  2'b01;
    localparam INST_SHFL_BFLY =  2'b10;
    localparam INST_SHFL_IDX =   2'b11;
    localparam INST_VOTE_BITS =  2;
    localparam INST_SHFL_BITS =  2;
    localparam INST_WGATHER =    4'h8;  
    localparam INST_M_MUL =      3'b000;
    localparam INST_M_MULHU =    3'b001;
    localparam INST_M_MULH =     3'b010;
    localparam INST_M_MULHSU =   3'b011;
    localparam INST_M_DIV =      3'b100;
    localparam INST_M_DIVU =     3'b101;
    localparam INST_M_REM =      3'b110;
    localparam INST_M_REMU =     3'b111;
    localparam INST_M_BITS =     3;
    function automatic logic inst_m_signed(input logic [INST_M_BITS-1:0] op);
        return (~op[0]);
    endfunction
    function automatic logic inst_m_is_mulx(input logic [INST_M_BITS-1:0] op);
        return (~op[2]);
    endfunction
    function automatic logic inst_m_is_mulh(input logic [INST_M_BITS-1:0] op);
        return (op[1:0] != 0);
    endfunction
    function automatic logic inst_m_signed_a(input logic [INST_M_BITS-1:0] op);
        return (op[1:0] != 1);
    endfunction
    function automatic logic inst_m_is_rem(input logic [INST_M_BITS-1:0] op);
        return op[1];
    endfunction
    localparam LSU_FMT_B =       3'b000;
    localparam LSU_FMT_H =       3'b001;
    localparam LSU_FMT_W =       3'b010;
    localparam LSU_FMT_D =       3'b011;
    localparam LSU_FMT_BU =      3'b100;
    localparam LSU_FMT_HU =      3'b101;
    localparam LSU_FMT_WU =      3'b110;
    localparam INST_LSU_LB =     4'b0000;
    localparam INST_LSU_LH =     4'b0001;
    localparam INST_LSU_LW =     4'b0010;
    localparam INST_LSU_LD =     4'b0011;  
    localparam INST_LSU_LBU =    4'b0100;
    localparam INST_LSU_LHU =    4'b0101;
    localparam INST_LSU_LWU =    4'b0110;  
    localparam INST_LSU_SB =     4'b1000;
    localparam INST_LSU_SH =     4'b1001;
    localparam INST_LSU_SW =     4'b1010;
    localparam INST_LSU_SD =     4'b1011;  
    localparam INST_LSU_FENCE =  4'b1111;
    localparam INST_LSU_BITS =   4;
    localparam INST_FENCE_BITS = 1;
    localparam INST_FENCE_D =    1'h0;
    localparam INST_FENCE_I =    1'h1;
    function automatic logic [2:0] inst_lsu_fmt(input logic [INST_LSU_BITS-1:0] op);
        return op[2:0];
    endfunction
    function automatic logic [1:0] inst_lsu_wsize(input logic [INST_LSU_BITS-1:0] op);
        return op[1:0];
    endfunction
    function automatic logic inst_lsu_is_fence(input logic [INST_LSU_BITS-1:0] op);
        return (op == INST_LSU_FENCE);
    endfunction
    localparam INST_FPU_ADD =    4'b0000;  
    localparam INST_FPU_MUL =    4'b0001;
    localparam INST_FPU_MADD =   4'b0010;  
    localparam INST_FPU_NMADD =  4'b0011;  
    localparam INST_FPU_DIV =    4'b0100;
    localparam INST_FPU_SQRT =   4'b0101;
    localparam INST_FPU_F2I =    4'b1000;  
    localparam INST_FPU_F2U =    4'b1001;  
    localparam INST_FPU_I2F =    4'b1010;  
    localparam INST_FPU_U2F =    4'b1011;  
    localparam INST_FPU_CMP =    4'b1100;  
    localparam INST_FPU_F2F =    4'b1101;  
    localparam INST_FPU_MISC =   4'b1110;  
    localparam INST_FPU_F2H =    4'b1111;
    localparam INST_FPU_BITS =   4;
    function automatic logic inst_fpu_is_class(input logic [INST_FPU_BITS-1:0] op, input logic [INST_FRM_BITS-1:0] frm);
        return (op == INST_FPU_MISC && frm == 3);
    endfunction
    function automatic logic inst_fpu_is_mvxw(input logic [INST_FPU_BITS-1:0] op, input logic [INST_FRM_BITS-1:0] frm);
        return (op == INST_FPU_MISC && frm == 4);
    endfunction
    localparam INST_SFU_TMC =    4'h0;
    localparam INST_SFU_WSPAWN = 4'h1;
    localparam INST_SFU_SPLIT =  4'h2;
    localparam INST_SFU_JOIN =   4'h3;
    localparam INST_SFU_BAR =    4'h4;
    localparam INST_SFU_PRED =   4'h5;
    localparam INST_SFU_CSRRW =  4'h6;
    localparam INST_SFU_CSRRS =  4'h7;
    localparam INST_SFU_CSRRC =  4'h8;
    localparam INST_SFU_WSYNC =  4'hA;
    localparam INST_SFU_BITS =   4;
    function automatic logic [3:0] inst_sfu_csr(input logic [2:0] funct3);
        return (4'h6 + 4'(funct3[1:0]) - 4'h1);
    endfunction
    function automatic logic inst_sfu_is_wctl(input logic [INST_SFU_BITS-1:0] op);
        return (op == INST_SFU_TMC)
            || (op == INST_SFU_WSPAWN)
            || (op == INST_SFU_SPLIT)
            || (op == INST_SFU_JOIN)
            || (op == INST_SFU_BAR)
            || (op == INST_SFU_PRED)
            || (op == INST_SFU_WSYNC);
    endfunction
    function automatic logic inst_sfu_is_csr(input logic [INST_SFU_BITS-1:0] op);
        return (op >= 6 && op <= 8);
    endfunction
    localparam ISSUE_ISW_BITS = $clog2(1);
    localparam ISSUE_ISW_SIZEW = $clog2(1 + 1);
    localparam ISSUE_ISW_W = (((ISSUE_ISW_BITS) > 0) ? (ISSUE_ISW_BITS) : 1);
    localparam PER_ISSUE_WARPS = 4 / 1;
    localparam ISSUE_WIS_BITS = $clog2(PER_ISSUE_WARPS);
    localparam ISSUE_WIS_W = (((ISSUE_WIS_BITS) > 0) ? (ISSUE_WIS_BITS) : 1);
    localparam NUM_TRAP_CSRS = 5;
    localparam DISPATCH_QSIZE = 4;
    localparam PER_OPC_WARPS = PER_ISSUE_WARPS / 1;
    localparam PER_OPC_NW_BITS = $clog2(PER_OPC_WARPS);
    localparam PER_OPC_NW_W = (((PER_OPC_NW_BITS) > 0) ? (PER_OPC_NW_BITS) : 1);
    function automatic logic [NW_WIDTH-1:0] wis_to_wid(
        input logic [ISSUE_WIS_W-1:0] wis,
        input logic [ISSUE_ISW_W-1:0] isw
    );
        if (ISSUE_WIS_BITS == 0) begin
            wis_to_wid = NW_WIDTH'(isw);
        end else if (ISSUE_ISW_BITS == 0) begin
            wis_to_wid = NW_WIDTH'(wis);
        end else begin
            wis_to_wid = NW_WIDTH'({wis, isw});
        end
    endfunction
    function automatic logic [ISSUE_ISW_W-1:0] wid_to_isw(
        input logic [NW_WIDTH-1:0] wid
    );
        if (ISSUE_ISW_BITS != 0) begin
            wid_to_isw = wid[ISSUE_ISW_W-1:0];
        end else begin
            wid_to_isw = 0;
        end
    endfunction
    function automatic logic [ISSUE_WIS_W-1:0] wid_to_wis(
        input logic [NW_WIDTH-1:0] wid
    );
        if (ISSUE_WIS_BITS != 0) begin
            wid_to_wis = ISSUE_WIS_W'(wid >> ISSUE_ISW_BITS);
        end else begin
            wid_to_wis = 0;
        end
    endfunction
    typedef struct packed {
        logic [4-1:0] tmask;
    } tmc_t;
    typedef struct packed {
        logic [4-1:0]  wmask;
        logic [PC_BITS-1:0]     pc;
    } wspawn_t;
    typedef struct packed {
        logic                   is_dvg;
        logic [4-1:0] then_tmask;
        logic [4-1:0] else_tmask;
        logic [PC_BITS-1:0]     next_pc;
    } split_t;
    typedef struct packed {
        logic [4-1:0] tmask;
        logic [DV_STACK_SIZEW-1:0] stack_ptr;
    } join_t;
    typedef struct packed {
        logic [NB_WIDTH-1:0]    id;
        logic                   is_event;
        logic                   is_global;
        logic                   is_arrive;
        logic                   is_sync;
        logic                   phase;
        logic [BAR_SIZE_W-1:0]  size_m1;
    } barrier_t;
    typedef struct packed {
        logic [NB_WIDTH-1:0] id;
        logic [NC_WIDTH-1:0] size_m1;
        logic [NC_WIDTH-1:0] core_id;
    } gbar_req_t;
    typedef struct packed {
        logic [NB_WIDTH-1:0] id;
    } gbar_rsp_t;
    typedef struct packed {
        logic [BAR_ADDR_W-1:0] addr;
        logic                  is_done;
    } txbar_t;
    typedef struct packed {
        logic                         rw;
        logic [VX_DCR_ADDR_WIDTH-1:0] addr;
        logic [VX_DCR_DATA_WIDTH-1:0] data;
    } dcr_req_t;
    typedef struct packed {
        logic [VX_DCR_DATA_WIDTH-1:0] data;
    } dcr_rsp_t;
    localparam FRAG_STAMP_BITS = 2 * (15 - 1) + 4 + 16;
    localparam FRAG_QUAD_LANES = 4;
    localparam FRAG_LANE_BITS  = FRAG_STAMP_BITS / FRAG_QUAD_LANES;
    localparam KMU_FRAG_BITS = 0;
    localparam KMU_FRAG_PAYLOAD_BITS = 0;
    localparam KMU_COMPUTE_BITS = 3*32                     
                                + 3*32                     
                                + 3*(CTA_TID_WIDTH+1)      
                                + (CTA_TID_WIDTH+1)        
                                + 3*CTA_TID_WIDTH          
                                + (NW_WIDTH+1)             
                                + 1;                       
    localparam KMU_ARGS_BITS = (((KMU_COMPUTE_BITS) > (KMU_FRAG_PAYLOAD_BITS)) ? (KMU_COMPUTE_BITS) : (KMU_FRAG_PAYLOAD_BITS)) + 1;
    typedef struct packed {
        logic [KMU_ARGS_BITS-KMU_COMPUTE_BITS-1:0] __padding;
        logic [2:0][31:0]              grid_dim;
        logic [2:0][31:0]              block_idx;
        logic [2:0][CTA_TID_WIDTH:0]   block_dim;
        logic [CTA_TID_WIDTH:0]        block_size;
        logic [2:0][CTA_TID_WIDTH-1:0] warp_step;
        logic [NW_WIDTH:0]             cluster_size;
        logic                          is_first_of_cluster;
    } kmu_compute_args_t;
    typedef union packed {
        kmu_compute_args_t  compute;
    } kmu_args_t;
    typedef struct packed {
        logic                              kind;    
        logic [PC_BITS-1:0]                PC;
        logic [PC_BITS-1:0]                entry;
        logic [32-1:0] param;
        logic [7:0]                        ctx_id;
        logic [14:0]    aligned_lmem_size;
        kmu_args_t                         args;    
    } kmu_req_t;
    localparam KMU_DATAW = $bits(kmu_req_t);
    localparam KMU_KIND_COMPUTE  = 1'b0;    
    localparam KMU_KIND_FRAGMENT = 1'b1;    
    localparam KMU_KIND_BITS     = 1;
    localparam KMU_DEST_W = ((($clog2(1 * 1)) > 0) ? ($clog2(1 * 1)) : 1);
    localparam KMU_DEST_LSB_SOCKET  = 0;
    localparam KMU_DEST_LSB_CLUSTER = $clog2(1);
    localparam KMU_DEST_LSB_DEVICE  = KMU_DEST_LSB_CLUSTER + $clog2(NUM_SOCKETS);
    typedef struct packed {
        logic [NCTA_WIDTH-1:0] cta_id;
        logic [NW_WIDTH-1:0] cta_rank;
        logic [NW_WIDTH:0] cta_size;
        logic [2:0][31:0] block_idx;
        logic [2:0][CTA_TID_WIDTH:0] block_dim;
        logic [2:0][31:0] grid_dim;
        logic [PC_BITS-1:0] entry;
        logic [32-1:0] param;
        logic [32-1:0] lmem_addr;
        logic [31:0] cluster_size;
    } cta_csrs_t;
    typedef struct packed {
        logic [NW_WIDTH:0]              cta_size;
        logic [2:0][31:0]               block_idx;
        logic [2:0][CTA_TID_WIDTH:0]    block_dim;
        logic [2:0][31:0]               grid_dim;
        logic [PC_BITS-1:0]             entry;
        logic [32-1:0] param;
        logic [32-1:0] lmem_addr;
        logic [31:0]                    cluster_size;
    } cta_ctx_t;
    localparam CTA_TID_LANE_BITS = 3 * CTA_TID_WIDTH;
    localparam LANE_LAUNCH_BITS = CTA_TID_LANE_BITS;
    typedef logic [LANE_LAUNCH_BITS-1:0] cta_lane_t;
    typedef struct packed {
        logic [NW_WIDTH-1:0]                     cta_rank;
        cta_lane_t [4-1:0]     lane_launch;
    } cta_warp_t;
    localparam INST_ARGS_BITS = 3 + ALU_TYPE_BITS + 20 + 2;
    typedef struct packed {
        logic [1:0] __padding;
        logic use_PC;
        logic use_imm;
        logic is_w;
        logic [ALU_TYPE_BITS-1:0] xtype;
        logic [19:0] imm20;
    } alu_args_t;
    typedef struct packed {
        logic [1:0] __padding;
        logic use_PC;
        logic use_imm;
        logic is_rvc;
        logic [ALU_TYPE_BITS-1:0] xtype;
        logic [19:0] imm20;
    } br_args_t;
    typedef struct packed {
        logic [(INST_ARGS_BITS-INST_FRM_BITS-INST_FMT_BITS)-1:0] __padding;
        logic [INST_FRM_BITS-1:0] frm;
        logic [INST_FMT_BITS-1:0] fmt;
    } fpu_args_t;
    typedef struct packed {
        logic [(INST_ARGS_BITS-1-1-12-2-1-1-$bits(amo_op_e)-2-2)-1:0] __padding;
        logic [1:0]                 export_mask;
        logic                       amo_valid;
        logic                       amo_unsigned;
        amo_op_e                    amo_op;
        logic                       amo_aq;
        logic                       amo_rl;
        logic [1:0]                 pack;
        logic                       is_store;
        logic                       is_float;
        logic [11:0]                offset;
    } lsu_args_t;
    typedef struct packed {
        logic [(INST_ARGS_BITS-1-12-5)-1:0] __padding;
        logic use_imm;
        logic [12-1:0] addr;
        logic [4:0] imm5;
    } csr_args_t;
    typedef struct packed {
        logic [(INST_ARGS_BITS-3)-1:0] __padding;
        logic is_cond_neg;
        logic is_sync_bar;
        logic is_bar_arrive;
    } wctl_args_t;
    typedef union packed {
        alu_args_t  alu;
        br_args_t   br;
        fpu_args_t  fpu;
        lsu_args_t  lsu;
        csr_args_t  csr;
        wctl_args_t wctl;
    } op_args_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]  uuid;
        logic [NW_WIDTH-1:0]    wid;
        logic [NCTA_WIDTH-1:0]  cta_id;
        logic [4-1:0] tmask;
        logic [PC_BITS-1:0]     PC;
        logic [31:0]            instr;
    } fetch_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]      uuid;
        logic [NW_WIDTH-1:0]        wid;
        logic [NCTA_WIDTH-1:0]      cta_id;
        logic [4-1:0]    tmask;
        logic [PC_BITS-1:0]         PC;
        logic [EX_BITS-1:0]         ex_type;
        logic [INST_OP_BITS-1:0]    op_type;
        op_args_t                   op_args;
        logic                       wb;
        logic [NUM_XREGS-1:0]       rd_xregs;
        logic [NUM_XREGS-1:0]       wr_xregs;
        logic [NUM_SRC_OPDS-1:0]    used_rs;
        logic [NUM_REGS_BITS-1:0]   rd;
        logic [BYTESEL_BITS-1:0]    bytesel;
        logic [NUM_REGS_BITS-1:0]   rs1;
        logic [NUM_REGS_BITS-1:0]   rs2;
        logic [NUM_REGS_BITS-1:0]   rs3;
    } decode_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]      uuid;
        logic [NW_WIDTH-1:0]        wid;
        logic [NCTA_WIDTH-1:0]      cta_id;
        logic [4-1:0]    tmask;
        logic [PC_BITS-1:0]         PC;
        logic [EX_BITS-1:0]         ex_type;
        logic [INST_OP_BITS-1:0]    op_type;
        op_args_t                   op_args;
        logic                       wb;
        logic [NUM_XREGS-1:0]       rd_xregs;
        logic [NUM_XREGS-1:0]       wr_xregs;
        logic [NUM_SRC_OPDS-1:0]    used_rs;
        logic [NUM_REGS_BITS-1:0]   rd;
        logic [BYTESEL_BITS-1:0]    bytesel;
        logic [NUM_REGS_BITS-1:0]   rs1;
        logic [NUM_REGS_BITS-1:0]   rs2;
        logic [NUM_REGS_BITS-1:0]   rs3;
        logic                       fu_lock;
        logic                       fu_unlock;
    } ibuffer_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]      uuid;
        logic [ISSUE_WIS_W-1:0]     wis;
        logic [NCTA_WIDTH-1:0]      cta_id;
        logic [4-1:0]    tmask;
        logic [PC_BITS-1:0]         PC;
        logic [EX_BITS-1:0]         ex_type;
        logic [INST_OP_BITS-1:0]    op_type;
        op_args_t                   op_args;
        logic                       wb;
        logic [NUM_XREGS-1:0]       wr_xregs;
        logic [NUM_SRC_OPDS-1:0]    used_rs;
        logic [NUM_REGS_BITS-1:0]   rd;
        logic [BYTESEL_BITS-1:0]    bytesel;
        logic [NUM_REGS_BITS-1:0]   rs1;
        logic [NUM_REGS_BITS-1:0]   rs2;
        logic [NUM_REGS_BITS-1:0]   rs3;
    } scoreboard_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]              uuid;
        logic [ISSUE_WIS_W-1:0]             wis;
        logic [NCTA_WIDTH-1:0]              cta_id;
        logic [SIMD_IDX_W-1:0]              sid;
        logic [4-1:0]             tmask;
        logic [PC_BITS-1:0]                 PC;
        logic [EX_BITS-1:0]                 ex_type;
        logic [INST_OP_BITS-1:0]            op_type;
        op_args_t                           op_args;
        logic                               wb;
        logic [NUM_XREGS-1:0]               wr_xregs;
        logic [NUM_REGS_BITS-1:0]           rd;
        logic [BYTESEL_BITS-1:0]            bytesel;
        logic [4-1:0][32-1:0]  rs1_data;
        logic [4-1:0][32-1:0]  rs2_data;
        logic [4-1:0][32-1:0]  rs3_data;
        logic                               sop;
        logic                               eop;
    } operands_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]              uuid;
        logic [ISSUE_WIS_W-1:0]             wis;
        logic [NCTA_WIDTH-1:0]              cta_id;
        logic [SIMD_IDX_W-1:0]              sid;
        logic [4-1:0]             tmask;
        logic [PC_BITS-1:0]                 PC;
        logic                               wb;
        logic [NUM_XREGS-1:0]               wr_xregs;
        logic [NUM_REGS_BITS-1:0]           rd;
        logic [BYTESEL_BITS-1:0]            bytesel;
        logic [INST_OP_BITS-1:0]            op_type;
        op_args_t                           op_args;
        logic [4-1:0][32-1:0]  rs1_data;
        logic [4-1:0][32-1:0]  rs2_data;
        logic [4-1:0][32-1:0]  rs3_data;
        logic                               sop;
        logic                               eop;
    } dispatch_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]              uuid;
        logic [NW_WIDTH-1:0]                wid;
        logic [NCTA_WIDTH-1:0]              cta_id;
        logic [SIMD_IDX_W-1:0]              sid;
        logic [4-1:0]             tmask;
        logic [PC_BITS-1:0]                 PC;
        logic                               wb;
        logic [NUM_XREGS-1:0]               wr_xregs;
        logic [NUM_REGS_BITS-1:0]           rd;
        logic [BYTESEL_BITS-1:0]            bytesel;
        logic [4-1:0][32-1:0]  data;
        logic                               sop;
        logic                               eop;
    } commit_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]              uuid;
        logic [ISSUE_WIS_W-1:0]             wis;
        logic [PER_ISSUE_WARPS-1:0]         eop_wis;  
        logic [NCTA_WIDTH-1:0]              cta_id;
        logic [SIMD_IDX_W-1:0]              sid;
        logic [4-1:0]             tmask;
        logic [PC_BITS-1:0]                 PC;
        logic                               wb;
        logic [NUM_XREGS-1:0]               wr_xregs;
        logic [NUM_REGS_BITS-1:0]           rd;
        logic [4-1:0][XLENB-1:0]  byteen;
        logic [4-1:0][32-1:0]  data;
        logic                               sop;
        logic                               eop;
    } writeback_t;
    typedef struct packed {
        logic [UUID_WIDTH-1:0]              uuid;
        logic [NW_WIDTH-1:0]                wid;
        logic [NCTA_WIDTH-1:0]              cta_id;
        logic [4-1:0]            tmask;
        logic [PC_BITS-1:0]                 PC;
    } schedule_t;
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
    } alu_header_t; 
    typedef struct packed { 
        alu_header_t              header; 
        logic [INST_OP_BITS-1:0]         op_type; 
        op_args_t                        op_args; 
        logic [4-1:0][32-1:0] rs1_data; 
        logic [4-1:0][32-1:0] rs2_data; 
        logic [4-1:0][32-1:0] rs3_data; 
    } alu_execute_t; 
    typedef struct packed { 
        alu_header_t              header; 
        logic [4-1:0][32-1:0] data; 
    } alu_result_t;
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
    } lsu_header_t; 
    typedef struct packed { 
        lsu_header_t              header; 
        logic [INST_OP_BITS-1:0]         op_type; 
        op_args_t                        op_args; 
        logic [4-1:0][32-1:0] rs1_data; 
        logic [4-1:0][32-1:0] rs2_data; 
        logic [4-1:0][32-1:0] rs3_data; 
    } lsu_execute_t; 
    typedef struct packed { 
        lsu_header_t              header; 
        logic [4-1:0][32-1:0] data; 
    } lsu_result_t;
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
    } sfu_header_t; 
    typedef struct packed { 
        sfu_header_t              header; 
        logic [INST_OP_BITS-1:0]         op_type; 
        op_args_t                        op_args; 
        logic [4-1:0][32-1:0] rs1_data; 
        logic [4-1:0][32-1:0] rs2_data; 
        logic [4-1:0][32-1:0] rs3_data; 
    } sfu_execute_t; 
    typedef struct packed { 
        sfu_header_t              header; 
        logic [4-1:0][32-1:0] data; 
    } sfu_result_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] reads;
        logic [PERF_CTR_BITS-1:0] writes;
        logic [PERF_CTR_BITS-1:0] read_misses;
        logic [PERF_CTR_BITS-1:0] write_misses;
        logic [PERF_CTR_BITS-1:0] evictions;
        logic [PERF_CTR_BITS-1:0] bank_stalls;
        logic [PERF_CTR_BITS-1:0] mshr_stalls;
        logic [PERF_CTR_BITS-1:0] mem_stalls;
        logic [PERF_CTR_BITS-1:0] crsp_stalls;
    } cache_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] reads;
        logic [PERF_CTR_BITS-1:0] writes;
        logic [PERF_CTR_BITS-1:0] bank_stalls;
        logic [PERF_CTR_BITS-1:0] crsp_stalls;
    } lmem_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] misses;
    } coalescer_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] tlb_reads;
        logic [PERF_CTR_BITS-1:0] tlb_hits;
        logic [PERF_CTR_BITS-1:0] tlb_misses;
        logic [PERF_CTR_BITS-1:0] tlb_evictions;
        logic [PERF_CTR_BITS-1:0] ptw_walks;
        logic [PERF_CTR_BITS-1:0] ptw_latency;
    } mmu_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] reads;
        logic [PERF_CTR_BITS-1:0] writes;
        logic [PERF_CTR_BITS-1:0] latency;
    } mem_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] idles;
        logic [PERF_CTR_BITS-1:0] active_warps;
        logic [PERF_CTR_BITS-1:0] stalled_warps;
        logic [PERF_CTR_BITS-1:0] issued_warps;
        logic [PERF_CTR_BITS-1:0] issued_threads;
        logic [PERF_CTR_BITS-1:0] branches;
        logic [PERF_CTR_BITS-1:0] divergence;
    } sched_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] stalls;
    } fetch_perf_t;
    typedef struct packed {
        logic [PERF_CTR_BITS-1:0] ibf_stalls;
        logic [PERF_CTR_BITS-1:0] scb_stalls;
        logic [PERF_CTR_BITS-1:0] opd_stalls;
        logic [NUM_EX_UNITS-1:0][PERF_CTR_BITS-1:0] dispatch_stalls;
        logic [NUM_EX_UNITS-1:0][PERF_CTR_BITS-1:0] dispatch_instrs;
    } issue_perf_t;
    typedef struct packed {
        cache_perf_t icache;
        cache_perf_t dcache;
        cache_perf_t l2cache;
        cache_perf_t l3cache;
        lmem_perf_t  lmem;
        coalescer_perf_t coalescer;
        mem_perf_t   mem;
    } sysmem_perf_t;
    typedef struct packed {
        sched_perf_t              sched;
        fetch_perf_t              fetch;
        issue_perf_t              issue;
        logic [PERF_CTR_BITS-1:0] ifetches;
        logic [PERF_CTR_BITS-1:0] loads;
        logic [PERF_CTR_BITS-1:0] stores;
        logic [PERF_CTR_BITS-1:0] ifetch_latency;
        logic [PERF_CTR_BITS-1:0] load_latency;
   } pipeline_perf_t;
    localparam LSU_WORD_SIZE        = XLENB;
    localparam LSU_ADDR_WIDTH	    = (32 - $clog2(LSU_WORD_SIZE));
    localparam LSU_MEM_BATCHES      = 1;
    localparam LSU_TAG_ID_BITS      = ($clog2(8) + $clog2(LSU_MEM_BATCHES));
    localparam LSU_TAG_WIDTH        = (UUID_WIDTH + LSU_TAG_ID_BITS);
    localparam LSU_NUM_REQS	        = 1 * 4;
    localparam LSU_QUEUE_OUT_SIZE   = (((8) > (16 / LSU_WORD_SIZE)) ? (8) : (16 / LSU_WORD_SIZE));
    localparam LMEM_TAG_WIDTH_BASE  = LSU_TAG_WIDTH + $clog2(1);
    localparam LMEM_TAG_WIDTH       = LMEM_TAG_WIDTH_BASE;
    localparam LSU_CLIENT_TAG_WIDTH = $bits(lsu_header_t) + INST_LSU_BITS
                                    + (4 * $clog2(LSU_WORD_SIZE))
                                    + (((8) > 1) ? $clog2(8) : 1) + 1;
    typedef struct packed {
        logic                                                       rw;
        logic [4-1:0]                           mask;
        logic [4-1:0][LSU_WORD_SIZE-1:0]        byteen;
        logic [4-1:0][LSU_ADDR_WIDTH-1:0]       addr;
        logic [4-1:0][MEM_ATTR_WIDTH-1:0]       attr;
        logic [4-1:0][(LSU_WORD_SIZE*8)-1:0]    data;
        logic [LSU_CLIENT_TAG_WIDTH-1:0]                            tag;
    } lsu_req_data_t;
    typedef struct packed {
        logic [4-1:0]                           mask;
        logic [4-1:0][(LSU_WORD_SIZE*8)-1:0]    data;
        logic [LSU_CLIENT_TAG_WIDTH-1:0]                            tag;
        logic                                                       sop;
        logic                                                       eop;
    } lsu_rsp_data_t;
    localparam DXA_LMEM_ATTR_W = (BAR_ADDR_W + 1);
    localparam DXA_LMEM_ENGINE_TAG_W = UUID_WIDTH + 1;
    localparam DXA_LMEM_TAG_W = DXA_LMEM_ENGINE_TAG_W + NC_BITS;
    localparam DXA_LMEM_OUT_TAG_W = DXA_LMEM_TAG_W + ((1 > 1) ? $clog2(((1 + 1 - 1) / (1))) : 0);
    localparam TCU_LMEM_ATTR_W = 1;
    localparam TCU_LMEM_BLK_TAG_W = UUID_WIDTH + 1;
    localparam TCU_LMEM_NUM_MASTERS = 1 + 1;
    localparam TCU_LMEM_TAG_W = TCU_LMEM_BLK_TAG_W + ((TCU_LMEM_NUM_MASTERS > 1) ? $clog2(((TCU_LMEM_NUM_MASTERS + 1 - 1) / (1))) : 0);
    localparam LMEM_DMA_EN         = (0 + 0) != 0;
    localparam LMEM_DMA_DATA_SIZE  = 4 * LSU_WORD_SIZE;
    localparam LMEM_DMA_ADDR_WIDTH = 14 - $clog2(4 * LSU_WORD_SIZE);
    localparam LMEM_DMA_ATTR_W     = (((DXA_LMEM_ATTR_W) > (TCU_LMEM_ATTR_W)) ? (DXA_LMEM_ATTR_W) : (TCU_LMEM_ATTR_W));
    localparam LMEM_DMA_DXA_IDX    = 0;
    localparam LMEM_DMA_TCU_IDX    = LMEM_DMA_DXA_IDX + 0;
    localparam LMEM_DMA_INPUTS     = 0 + 0;
    localparam LMEM_DMA_IN_TAG_MAX = (((DXA_LMEM_OUT_TAG_W) > (TCU_LMEM_TAG_W)) ? (DXA_LMEM_OUT_TAG_W) : (TCU_LMEM_TAG_W));
    localparam LMEM_DMA_TAG_WIDTH  = LMEM_DMA_IN_TAG_MAX + ((LMEM_DMA_INPUTS > 1) ? $clog2(((LMEM_DMA_INPUTS + 1 - 1) / (1))) : 0);
    localparam ICACHE_WORD_SIZE	    = 4;
    localparam ICACHE_ADDR_WIDTH	= (32 - $clog2(ICACHE_WORD_SIZE));
    localparam ICACHE_LINE_SIZE	    = 64;
    localparam ICACHE_TAG_ID_BITS	= NW_WIDTH;
    localparam ICACHE_FETCH_TAG_WIDTH = (UUID_WIDTH + ICACHE_TAG_ID_BITS);
    localparam ICACHE_TAG_WIDTH_BASE = (ICACHE_FETCH_TAG_WIDTH + 1);
    localparam ICACHE_TAG_WIDTH       = ICACHE_TAG_WIDTH_BASE;
    localparam ICACHE_MEM_DATA_WIDTH = (ICACHE_LINE_SIZE * 8);
    localparam ICACHE_MEM_TAG_WIDTH = 
        (
        (UUID_WIDTH + $clog2(16) + $clog2(((1 + 1 - 1) / (1)))) + (((((1) > 0) ? (1) : 1) > 1) ? $clog2((((((1) > 0) ? (1) : 1) + 1 - 1) / (1))) : 0));
    localparam DCACHE_WORD_SIZE	    = 8;
    localparam DCACHE_ADDR_WIDTH	= (32 - $clog2(DCACHE_WORD_SIZE));
    localparam DCACHE_LINE_SIZE 	= 64;
    localparam DCACHE_SECTOR_SIZE   = 64;
    localparam DCACHE_CHANNELS	    = ((((4 * LSU_WORD_SIZE) / DCACHE_WORD_SIZE) > 0) ? ((4 * LSU_WORD_SIZE) / DCACHE_WORD_SIZE) : 1);
    localparam DCACHE_NUM_REQS	    = 1 * DCACHE_CHANNELS;
    localparam DCACHE_NUM_BANKS     = 1;
    localparam L1_MEM_PORTS         = 1;
    localparam DCACHE_MERGED_REQS   = (4 * LSU_WORD_SIZE) / DCACHE_WORD_SIZE;
    localparam DCACHE_MEM_BATCHES   = ((DCACHE_MERGED_REQS + DCACHE_CHANNELS - 1) / (DCACHE_CHANNELS));
    localparam DCACHE_TAG_ID_BITS   = ($clog2(LSU_QUEUE_OUT_SIZE) + $clog2(DCACHE_MEM_BATCHES));
    localparam DCACHE_CORE_TAG_WIDTH = (UUID_WIDTH + DCACHE_TAG_ID_BITS);
    localparam DCACHE_TAG_WIDTH_BASE = (DCACHE_CORE_TAG_WIDTH + 1);
    localparam DCACHE_TAG_WIDTH       = DCACHE_TAG_WIDTH_BASE;
    localparam DCACHE_MEM_DATA_WIDTH = (DCACHE_SECTOR_SIZE * 8);
    localparam DCACHE_MEM_TAG_WIDTH = 
        (
        ((((
        (UUID_WIDTH + $clog2(16) + $clog2(((DCACHE_NUM_BANKS + L1_MEM_PORTS - 1) / (L1_MEM_PORTS))))) > (
        ($clog2(((DCACHE_NUM_REQS + L1_MEM_PORTS - 1) / (L1_MEM_PORTS))) + $clog2(DCACHE_SECTOR_SIZE / DCACHE_WORD_SIZE) + 
        (DCACHE_TAG_WIDTH + ((1 > (((1) > 0) ? (1) : 1)) ? $clog2(((1 + (((1) > 0) ? (1) : 1) - 1) / ((((1) > 0) ? (1) : 1)))) : 0))))) ? (
        (UUID_WIDTH + $clog2(16) + $clog2(((DCACHE_NUM_BANKS + L1_MEM_PORTS - 1) / (L1_MEM_PORTS))))) : (
        ($clog2(((DCACHE_NUM_REQS + L1_MEM_PORTS - 1) / (L1_MEM_PORTS))) + $clog2(DCACHE_SECTOR_SIZE / DCACHE_WORD_SIZE) + 
        (DCACHE_TAG_WIDTH + ((1 > (((1) > 0) ? (1) : 1)) ? $clog2(((1 + (((1) > 0) ? (1) : 1) - 1) / ((((1) > 0) ? (1) : 1)))) : 0))))) + 1) + (((((1) > 0) ? (1) : 1) > 1) ? $clog2((((((1) > 0) ? (1) : 1) + 1 - 1) / (1))) : 0));
    localparam DCACHE_IS_LLC        = !1 && !0;
    localparam L1_MEM_TAG_WIDTH     = (((ICACHE_MEM_TAG_WIDTH) > (DCACHE_MEM_TAG_WIDTH)) ? (ICACHE_MEM_TAG_WIDTH) : (DCACHE_MEM_TAG_WIDTH));
    localparam ICACHE_MEM_ARB_IDX   = 0;
    localparam DCACHE_MEM_ARB_IDX   = ICACHE_MEM_ARB_IDX + 1;
    localparam TCACHE_MEM_ARB_IDX   = DCACHE_MEM_ARB_IDX + 1;
    localparam RTCACHE_MEM_ARB_IDX  = TCACHE_MEM_ARB_IDX + 0;
    localparam DXA_MEM_ARB_IDX      = RTCACHE_MEM_ARB_IDX + 0;
    localparam SOCKET_MEM_ARB_REQS  = 2 + 0 + 0 + 0;
    localparam SOCKET_MEM_TAG_W1    = L1_MEM_TAG_WIDTH;
    localparam SOCKET_MEM_TAG_WIDTH = SOCKET_MEM_TAG_W1;
    localparam SOCKET_MEM_ARB_TAG_WIDTH = (SOCKET_MEM_TAG_WIDTH + $clog2(SOCKET_MEM_ARB_REQS));
    localparam L2_WORD_SIZE	        = 64;
    localparam L2_SECTOR_SIZE       = 64;
    localparam L2_SOCKET_REQS       = NUM_SOCKETS * L1_MEM_PORTS;
    localparam L2_GFX_REQS          = 0 + 0;
    localparam L2_GFX_RASTER_IDX    = L2_SOCKET_REQS;
    localparam L2_GFX_OM_IDX        = L2_GFX_RASTER_IDX + 0;
    localparam PTW_ON_L2            = ((0 != 0)
                                    && (1 == 1)
                                    && (1 != 0)
                                    && (0 == 0)) ? 1 : 0;
    localparam L2_PTW_REQS          = PTW_ON_L2;
    localparam L2_PTW_IDX           = L2_SOCKET_REQS + L2_GFX_REQS;
    localparam L2_NUM_REQS          = L2_SOCKET_REQS + L2_GFX_REQS + L2_PTW_REQS;
    localparam L2_NUM_BANKS         = 1;
    localparam L2_MEM_PORTS         = 1;
    localparam L2_TAG_WIDTH         = SOCKET_MEM_ARB_TAG_WIDTH;
    localparam L1_TLB_ID_WIDTH       = $clog2(4);
    localparam TLB_SOCKET_ID_WIDTH   = L1_TLB_ID_WIDTH + ((2 > 1) ? $clog2(((2 + 1 - 1) / (1))) : 0);
    localparam TLB_CLUSTER_ID_WIDTH  = TLB_SOCKET_ID_WIDTH + ((NUM_SOCKETS > 1) ? $clog2(((NUM_SOCKETS + 1 - 1) / (1))) : 0);
    localparam L2_TLB_SLOT_WIDTH     = $clog2(8);
    localparam TLB_DEV_ID_WIDTH      = L2_TLB_SLOT_WIDTH + ((1 > 1) ? $clog2(((1 + 1 - 1) / (1))) : 0);
    localparam L2_MEM_DATA_WIDTH	= (L2_SECTOR_SIZE * 8);
    localparam L2_MEM_TAG_WIDTH     = 
        ((((
        (UUID_WIDTH + $clog2(16) + $clog2(((L2_NUM_BANKS + L2_MEM_PORTS - 1) / (L2_MEM_PORTS))))) > (
        ($clog2(((L2_NUM_REQS + L2_MEM_PORTS - 1) / (L2_MEM_PORTS))) + $clog2(L2_SECTOR_SIZE / L2_WORD_SIZE) + L2_TAG_WIDTH))) ? (
        (UUID_WIDTH + $clog2(16) + $clog2(((L2_NUM_BANKS + L2_MEM_PORTS - 1) / (L2_MEM_PORTS))))) : (
        ($clog2(((L2_NUM_REQS + L2_MEM_PORTS - 1) / (L2_MEM_PORTS))) + $clog2(L2_SECTOR_SIZE / L2_WORD_SIZE) + L2_TAG_WIDTH))) + 1);
    localparam L2_IS_LLC            = 1 && !0;
    localparam L3_WORD_SIZE	        = L2_SECTOR_SIZE;
    localparam L3_SECTOR_SIZE       = 64;
    localparam L3_PTW_IDX           = 1 * L2_MEM_PORTS;
    localparam L3_NUM_REQS	        = 1 * L2_MEM_PORTS
                                    + ((0 != 0) && (PTW_ON_L2 == 0) ? 1 : 0);
    localparam L3_NUM_BANKS         = 1;
    localparam L3_MEM_PORTS         = 0;
    localparam L3_TAG_WIDTH	        = L2_MEM_TAG_WIDTH;
    localparam L3_MEM_DATA_WIDTH	= (L3_SECTOR_SIZE * 8);
    localparam L3_MEM_TAG_WIDTH     = 
        ($clog2(((L3_NUM_REQS + L3_MEM_PORTS - 1) / (L3_MEM_PORTS))) + $clog2(L3_SECTOR_SIZE / L3_WORD_SIZE) + L3_TAG_WIDTH);
    localparam L3_IS_LLC            = 0;
    localparam VX_MEM_PORTS =           L3_MEM_PORTS;
    localparam VX_MEM_BYTEEN_WIDTH =    L3_SECTOR_SIZE;
    localparam VX_MEM_ADDR_WIDTH =      (32 - $clog2(L3_SECTOR_SIZE));
    localparam VX_MEM_DATA_WIDTH =      (L3_SECTOR_SIZE * 8);
    localparam VX_MEM_TAG_WIDTH =       L3_MEM_TAG_WIDTH;
    function automatic logic [SFU_WIDTH-1:0] op_to_sfu_type(
        input logic [INST_OP_BITS-1:0] op_type
    );
        case (op_type)
            INST_SFU_CSRRW,
            INST_SFU_CSRRS,
            INST_SFU_CSRRC: op_to_sfu_type = SFU_CSRS;
            default: op_to_sfu_type = SFU_WCTL;
        endcase
    endfunction
    function automatic logic [NUM_REGS_BITS-1:0] make_reg_num(input logic [REG_TYPE_BITS-1:0] rtype, logic [RV_REGS_BITS-1:0] idx);
        return (NUM_REGS_BITS'(rtype) << RV_REGS_BITS) | NUM_REGS_BITS'(idx);
    endfunction
    function automatic logic [REG_TYPE_BITS-1:0] get_reg_type(input logic [NUM_REGS_BITS-1:0] reg_num);
        return REG_TYPE_BITS'(reg_num >> RV_REGS_BITS);
    endfunction
    function automatic logic [RV_REGS_BITS-1:0] get_reg_idx(input logic [NUM_REGS_BITS-1:0] reg_num);
        return reg_num[RV_REGS_BITS-1:0];
    endfunction
    function automatic logic [UUID_WIDTH-1:0] get_uop_uuid(input logic [UUID_WIDTH-1:0] uuid, input logic [UOP_CTR_W-1:0] uop_idx);
        return uuid;
    endfunction
endpackage
