module VX_decode import
    VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire              clk,
    input wire              reset,
    VX_fetch_if       fetch_if,
    VX_decode_if     decode_if,
    VX_decode_sched_if decode_sched_if
);
    localparam OUT_DATAW = $bits(decode_t);
    reg [EX_BITS-1:0] ex_type;
    reg [INST_OP_BITS-1:0] op_type;
    op_args_t op_args;
    reg [NUM_SRC_OPDS:0][NUM_REGS_BITS-1:0] reg_ids;
    reg [NUM_SRC_OPDS:0] use_regs;
    reg [NUM_XREGS-1:0] rd_xregs;
    reg [NUM_XREGS-1:0] wr_xregs;
    reg [BYTESEL_BITS-1:0] bytesel;
    reg is_wstall;
    wire [31:0] instr = fetch_if.data.instr;
    wire [6:0] opcode = instr[6:0];
    wire [1:0] funct2 = instr[26:25];
    wire [2:0] funct3 = instr[14:12];
    wire [4:0] funct5 = instr[31:27];
    wire [6:0] funct7 = instr[31:25];
    wire [11:0] u_12  = instr[31:20];
    wire [4:0] rd  = instr[11:7];
    wire [4:0] rs1 = instr[19:15];
    wire [4:0] rs2 = instr[24:20];
    wire [4:0] rs3 = instr[31:27];
    wire is_itype_sh   = funct3[0] && ~funct3[1];
    wire is_csr_fflags = (u_12 == 12'h001);
    wire is_csr_frm    = (u_12 == 12'h002);
    wire is_csr_fcsr   = (u_12 == 12'h003);
    wire frm_is_dyn    = (funct3 == 3'b111);
    wire is_rd_zero    = (rd == 0);
    reg csr_write;
    always @(*) begin
        csr_write = 1'b0;
        unique case (funct3)
            3'b001,  
            3'b101:  
                csr_write = 1'b1;
            3'b010,  
            3'b011:  
                csr_write = (rs1 != 0);
            3'b110,  
            3'b111:  
                csr_write = (rs1 != 0);
            default: csr_write = 1'b0;
        endcase
    end
    wire [19:0] ui_imm  = instr[31:12];
    wire [11:0] i_imm   = is_itype_sh ? {7'b0, instr[24:20]} : u_12;
    wire [11:0] s_imm   = {funct7, rd};
    wire [11:0] b_imm   = {instr[31], instr[7], instr[30:25], instr[11:8]};
    wire [19:0] jal_imm = {instr[31], instr[19:12], instr[20], instr[30:21]};
    reg [INST_ALU_BITS-1:0] r_type;
    always @(*) begin
        case (funct3)
            3'h0: r_type = (opcode[5] && funct7[5]) ? INST_ALU_SUB : INST_ALU_ADD;
            3'h1: r_type = INST_ALU_SLL;
            3'h2: r_type = INST_ALU_SLT;
            3'h3: r_type = INST_ALU_SLTU;
            3'h4: r_type = INST_ALU_XOR;
            3'h5: r_type = funct7[5] ? INST_ALU_SRA : INST_ALU_SRL;
            3'h6: r_type = INST_ALU_OR;
            3'h7: r_type = INST_ALU_AND;
        endcase
    end
    reg [INST_BR_BITS-1:0] b_type;
    always @(*) begin
        case (funct3)
            3'h0: b_type = INST_BR_BEQ;
            3'h1: b_type = INST_BR_BNE;
            3'h4: b_type = INST_BR_BLT;
            3'h5: b_type = INST_BR_BGE;
            3'h6: b_type = INST_BR_BLTU;
            3'h7: b_type = INST_BR_BGEU;
            default: b_type = 'x;
        endcase
    end
    reg [INST_BR_BITS-1:0] s_type;
    always @(*) begin
        case (u_12)
            12'h000: s_type = INST_OP_BITS'(INST_BR_ECALL);
            12'h001: s_type = INST_OP_BITS'(INST_BR_EBREAK);
            12'h002: s_type = INST_OP_BITS'(INST_BR_URET);
            12'h102: s_type = INST_OP_BITS'(INST_BR_SRET);
            12'h302: s_type = INST_OP_BITS'(INST_BR_MRET);
            default: s_type = 'x;
        endcase
    end
    reg [INST_M_BITS-1:0] m_type;
    always @(*) begin
        case (funct3)
            3'h0: m_type = INST_M_MUL;
            3'h1: m_type = INST_M_MULH;
            3'h2: m_type = INST_M_MULHSU;
            3'h3: m_type = INST_M_MULHU;
            3'h4: m_type = INST_M_DIV;
            3'h5: m_type = INST_M_DIVU;
            3'h6: m_type = INST_M_REM;
            3'h7: m_type = INST_M_REMU;
        endcase
    end
    wire decode_is_rvc = 1'b0;
    always @(*) begin
        ex_type   = 'x;
        op_type   = 'x;
        op_args   = 'x;
        reg_ids   = 'x;
        use_regs  = '0;
        rd_xregs  = '0;
        wr_xregs  = '0;
        bytesel   = BYTESEL_DEFAULT;
        is_wstall = 0;
        case (opcode)
            INST_I: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(r_type);
                op_args.alu.xtype = ALU_TYPE_ARITH;
                op_args.alu.is_w = 0;
                op_args.alu.use_PC = 0;
                op_args.alu.use_imm = 1;
                op_args.alu.imm20 = {{(20-$bits(i_imm)+1){i_imm[$bits(i_imm)-1]}}, i_imm[$bits(i_imm)-2:0]};
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
            end
            INST_R: begin
                ex_type = EX_ALU;
                op_args.alu.is_w = 0;
                op_args.alu.use_PC = 0;
                op_args.alu.use_imm = 0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                case (funct7)
                    INST_R_F7_MUL: begin
                        op_type = INST_OP_BITS'(m_type);
                        op_args.alu.xtype = ALU_TYPE_MULDIV;
                    end
                    INST_R_F7_ZICOND: begin
                        op_type = funct3[1] ? INST_OP_BITS'(INST_ALU_CZNE) : INST_OP_BITS'(INST_ALU_CZEQ);
                        op_args.alu.xtype = ALU_TYPE_ARITH;
                    end
                    default: begin
                        op_type = INST_OP_BITS'(r_type);
                        op_args.alu.xtype = ALU_TYPE_ARITH;
                    end
                endcase
            end
            INST_LUI: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(INST_ALU_LUI);
                op_args.alu.xtype = ALU_TYPE_ARITH;
                op_args.alu.is_w = 0;
                op_args.alu.use_PC = 0;
                op_args.alu.use_imm = 1;
                op_args.alu.imm20 = ui_imm;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
            end
            INST_AUIPC: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(INST_ALU_AUIPC);
                op_args.alu.xtype = ALU_TYPE_ARITH;
                op_args.alu.is_w = 0;
                op_args.alu.use_PC = 1;
                op_args.alu.use_imm = 1;
                op_args.alu.imm20 = ui_imm;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
            end
            INST_JAL: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(INST_BR_JAL);
                op_args.br.xtype  = ALU_TYPE_BRANCH;
                op_args.br.use_PC = 1;
                op_args.br.use_imm= 1;
                op_args.br.imm20  = jal_imm;
                op_args.br.is_rvc = decode_is_rvc;
                is_wstall = 1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
            end
            INST_JALR: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(INST_BR_JALR);
                op_args.br.xtype  = ALU_TYPE_BRANCH;
                op_args.br.use_PC = 0;
                op_args.br.use_imm= 1;
                op_args.br.imm20  = {{(20-$bits(u_12)+1){u_12[$bits(u_12)-1]}}, u_12[$bits(u_12)-2:0]};
                op_args.br.is_rvc = decode_is_rvc;
                is_wstall = 1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
            end
            INST_B: begin
                ex_type = EX_ALU;
                op_type = INST_OP_BITS'(b_type);
                op_args.br.xtype  = ALU_TYPE_BRANCH;
                op_args.br.use_PC = 1;
                op_args.br.use_imm= 1;
                op_args.br.imm20  = {{(20-$bits(b_imm)+1){b_imm[$bits(b_imm)-1]}}, b_imm[$bits(b_imm)-2:0]};
                op_args.br.is_rvc = decode_is_rvc;
                is_wstall = 1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
            end
            INST_FENCE: begin
                ex_type = EX_LSU;
                op_type = INST_LSU_FENCE;
                op_args.lsu.is_store = 0;
                op_args.lsu.is_float = 0;
                op_args.lsu.pack     = 0;
                op_args.lsu.offset   = 0;
            end
            INST_SYS : begin
                if (funct3[1:0] != 0) begin
                    ex_type = EX_SFU;
                    op_type = INST_OP_BITS'(inst_sfu_csr(funct3));
                    op_args.csr.addr = u_12;
                    op_args.csr.use_imm = funct3[2];
                    op_args.csr.imm5 = rs1;
                    rd_xregs[XREG_0] = is_csr_fcsr || is_csr_fflags;
                    rd_xregs[XREG_1]    = is_csr_fcsr || is_csr_frm;
                    wr_xregs[XREG_0] = csr_write && (is_csr_fcsr || is_csr_fflags);
                    wr_xregs[XREG_1]    = csr_write && (is_csr_fcsr || is_csr_frm);
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = ~funct3[2];
                end else begin
                    ex_type = EX_ALU;
                    op_type = INST_OP_BITS'(s_type);
                    op_args.br.xtype  = ALU_TYPE_BRANCH;
                    op_args.br.use_imm= 1;
                    op_args.br.use_PC = 1;
                    op_args.br.imm20  = 20'd4;
                    op_args.br.is_rvc = decode_is_rvc;
                    is_wstall = 1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
                end
            end
            INST_FL,
            INST_L: begin
                ex_type = EX_LSU;
                op_type = INST_OP_BITS'({1'b0, funct3});
                op_args.lsu.is_store = 0;
                op_args.lsu.is_float = opcode[2];
                op_args.lsu.pack     = 0;
                op_args.lsu.offset   = u_12;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(opcode[2]), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
            end
            INST_FS,
            INST_S: begin
                ex_type = EX_LSU;
                op_type = INST_OP_BITS'({1'b1, funct3});
                op_args.lsu.is_store = 1;
                op_args.lsu.is_float = opcode[2];
                op_args.lsu.pack    = 0;
                op_args.lsu.offset   = s_imm;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(opcode[2]), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
            end
            INST_FMADD,   
            INST_FMSUB,   
            INST_FNMSUB,  
            INST_FNMADD:  
            begin
                ex_type = EX_FPU;
                op_type = INST_OP_BITS'({2'b00, 1'b1, opcode[3]});
                op_args.fpu.frm = funct3;
                op_args.fpu.fmt[0] = funct2[0];  
                op_args.fpu.fmt[1] = opcode[3] ^ opcode[2];  
                rd_xregs[XREG_1] = frm_is_dyn;
                wr_xregs[XREG_0] = 1'b1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
    reg_ids[RV_RS3]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs3)); 
    use_regs[RV_RS3] = 1'b1;
            end
            INST_FCI: begin
                ex_type = EX_FPU;
                op_args.fpu.frm = funct3;
                op_args.fpu.fmt[0] = funct2[0];  
                op_args.fpu.fmt[1] = rs2[1];  
                wr_xregs[XREG_0] = 1'b1;
                case (funct5)
                    5'b00000,  
                    5'b00001,  
                    5'b00010:  
                    begin
                        op_type = INST_OP_BITS'({2'b00, 1'b0, funct5[1]});
                        op_args.fpu.fmt[1] = funct5[0];  
                        rd_xregs[XREG_1] = frm_is_dyn;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                    end
                    5'b00100: begin
                        op_type = INST_OP_BITS'(INST_FPU_MISC);
                        op_args.fpu.frm = INST_FRM_BITS'(funct3[1:0]);
                        wr_xregs[XREG_0] = 1'b0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                    end
                    5'b00101: begin
                        op_type = INST_OP_BITS'(INST_FPU_MISC);
                        op_args.fpu.frm = INST_FRM_BITS'(funct3[0] ? 7 : 6);
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                    end
                    5'b00011: begin
                        op_type = INST_OP_BITS'(INST_FPU_DIV);
                        rd_xregs[XREG_1] = frm_is_dyn;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                    end
                    5'b01011: begin
                        op_type = INST_OP_BITS'(INST_FPU_SQRT);
                        rd_xregs[XREG_1] = frm_is_dyn;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                    end
                    5'b10100: begin
                        op_type = INST_OP_BITS'(INST_FPU_CMP);
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                    end
                    5'b11000: begin
                        op_type = (rs2[0]) ? INST_OP_BITS'(INST_FPU_F2U) : INST_OP_BITS'(INST_FPU_F2I);
                        rd_xregs[XREG_1] = frm_is_dyn;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                    end
                    5'b11010: begin
                        op_type = (rs2[0]) ? INST_OP_BITS'(INST_FPU_U2F) : INST_OP_BITS'(INST_FPU_I2F);
                        rd_xregs[XREG_1] = frm_is_dyn;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                    end
                    5'b11100: begin
                        if (funct3[0]) begin
                            op_type = INST_OP_BITS'(INST_FPU_MISC);
                            op_args.fpu.frm = INST_FRM_BITS'(3);
                        end else begin
                            op_type = INST_OP_BITS'(INST_FPU_MISC);
                            op_args.fpu.frm = INST_FRM_BITS'(4);
                        end
                        wr_xregs[XREG_0] = 1'b0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                    end
                    5'b11110: begin
                        op_type = INST_OP_BITS'(INST_FPU_MISC);
                        op_args.fpu.frm = INST_FRM_BITS'(5);
                        wr_xregs[XREG_0] = 1'b0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                    end
                default:;
                endcase
            end
            INST_EXT1: begin
                case (funct7)
                    7'h00: begin
                        ex_type = EX_SFU;
                        is_wstall = 1;
                        case (funct3)
                            3'h0: begin  
                                op_type = INST_OP_BITS'(INST_SFU_TMC);
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                            end
                            3'h1: begin  
                                op_type = INST_OP_BITS'(INST_SFU_WSPAWN);
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                                is_wstall = 1;  
                            end
                            3'h2: begin  
                                op_type = INST_OP_BITS'(INST_SFU_SPLIT);
                                op_args.wctl.is_cond_neg = rs2[0];
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
                            end
                            3'h3: begin  
                                op_type = INST_OP_BITS'(INST_SFU_JOIN);
                                op_args.wctl.is_cond_neg = 1'b0;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                            end
                            3'h4: begin  
                                op_type = INST_OP_BITS'(INST_SFU_BAR);
                                op_args.wctl.is_sync_bar = 1;
                                op_args.wctl.is_bar_arrive = 0;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                            end
                            3'h5: begin  
                                op_type = INST_OP_BITS'(INST_SFU_PRED);
                                op_args.wctl.is_cond_neg = rd[0];
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                            end
                            3'h6: begin  
                                op_type = INST_OP_BITS'(INST_SFU_BAR);
                                op_args.wctl.is_sync_bar = 0;
                                op_args.wctl.is_bar_arrive = ~is_rd_zero;
                                is_wstall = is_rd_zero;  
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                            end
                            3'h7: begin  
                                op_type = INST_OP_BITS'(INST_SFU_WSYNC);
                            end
                        endcase
                    end
                    7'h01: begin  
                        ex_type = EX_ALU;
                        op_args.alu.xtype = ALU_TYPE_OTHER;
                        op_args.alu.is_w = 0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
                        if (funct3[2]) begin
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                        end
                        op_type = INST_OP_BITS'(funct3);
                    end
                    7'h04: begin  
                        case (funct3)
                            3'h1: begin  
                                ex_type              = EX_LSU;
                                op_type              = INST_OP_BITS'(INST_LSU_LBU);
                                op_args.lsu.is_store = 0;
                                op_args.lsu.is_float = 1;
                                op_args.lsu.pack     = 2'b01;
                                op_args.lsu.offset   = '0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                            end
                            3'h2: begin  
                                ex_type              = EX_LSU;
                                op_type              = INST_OP_BITS'(INST_LSU_LHU);
                                op_args.lsu.is_store = 0;
                                op_args.lsu.is_float = 1;
                                op_args.lsu.pack     = 2'b10;
                                op_args.lsu.offset   = '0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_F), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
                            end
                            default:;
                        endcase
                    end
                    default:;
                endcase
            end
            INST_EXT2: begin
                case (funct3)
                3'h0: begin  
                    ex_type = EX_ALU;
                    op_args.alu.xtype = ALU_TYPE_OTHER;
                    op_args.alu.imm20 = {{18{1'b0}}, funct2};  
                    op_args.alu.is_w  = 0;
    reg_ids[RV_RD]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rd)); 
    use_regs[RV_RD] = 1'b1;
    reg_ids[RV_RS1]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs1)); 
    use_regs[RV_RS1] = 1'b1;
    reg_ids[RV_RS2]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs2)); 
    use_regs[RV_RS2] = 1'b1;
    reg_ids[RV_RS3]  = make_reg_num(REG_TYPE_BITS'(REG_TYPE_I), RV_REGS_BITS'(rs3)); 
    use_regs[RV_RS3] = 1'b1;
                    op_type = INST_OP_BITS'(INST_WGATHER);
                end
                default:;
                endcase
            end
            default:;
        endcase
    end
    wire wb = use_regs[RV_RD] && (reg_ids[RV_RD] != 0);
    VX_elastic_buffer #(
        .DATAW (OUT_DATAW),
        .SIZE  (0)
    ) req_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (fetch_if.valid),
        .ready_in  (fetch_if.ready),
        .data_in   ({fetch_if.data.uuid,  fetch_if.data.wid,  fetch_if.data.cta_id,  fetch_if.data.tmask,  fetch_if.data.PC,  ex_type,                op_type,                op_args,                wb,                rd_xregs,                wr_xregs,                use_regs[3:1],          reg_ids[RV_RD],    bytesel,                  reg_ids[RV_RS1],    reg_ids[RV_RS2],    reg_ids[RV_RS3]}),
        .data_out  ({decode_if.data.uuid, decode_if.data.wid, decode_if.data.cta_id, decode_if.data.tmask, decode_if.data.PC, decode_if.data.ex_type, decode_if.data.op_type, decode_if.data.op_args, decode_if.data.wb, decode_if.data.rd_xregs, decode_if.data.wr_xregs, decode_if.data.used_rs, decode_if.data.rd, decode_if.data.bytesel,   decode_if.data.rs1, decode_if.data.rs2, decode_if.data.rs3}),
        .valid_out (decode_if.valid),
        .ready_out (decode_if.ready)
    );
    wire fetch_fire = fetch_if.valid && fetch_if.ready;
    reg                  decode_sched_valid_r;
    reg                  decode_sched_unlock_r;
    reg [NW_WIDTH-1:0]   decode_sched_wid_r;
    always @(posedge clk) begin
        if (reset) begin
            decode_sched_valid_r <= 1'b0;
        end else begin
            decode_sched_valid_r  <= fetch_fire;
            decode_sched_unlock_r <= ~is_wstall;
            decode_sched_wid_r    <= fetch_if.data.wid;
        end
    end
    assign decode_sched_if.valid  = decode_sched_valid_r;
    assign decode_sched_if.wid    = decode_sched_wid_r;
    assign decode_sched_if.unlock = decode_sched_unlock_r;
    assign fetch_if.ibuf_pop = decode_if.ibuf_pop;
endmodule
