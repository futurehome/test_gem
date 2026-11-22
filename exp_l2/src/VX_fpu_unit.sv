module VX_fpu_unit import VX_gpu_pkg::*, VX_fpu_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire clk,
    input wire reset,
    VX_dispatch_if    dispatch_if [1],
    VX_commit_if     commit_if [1],
    VX_fpu_csr_if    fpu_csr_if[1]
);
    localparam BLOCK_SIZE = 1;
    localparam NUM_LANES  = 4;
    localparam PID_BITS   = $clog2(4 / NUM_LANES);
    localparam TAG_WIDTH  = (((2) > 1) ? $clog2(2) : 1);
    localparam PARTIAL_BW = (BLOCK_SIZE != 1) || (NUM_LANES != 4);
    VX_execute_if #(
        .data_t (fpu_execute_t)
    ) per_block_execute_if[BLOCK_SIZE]();
    VX_lane_dispatch #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (PARTIAL_BW ? 3 : 0)
    ) lane_dispatch (
        .clk        (clk),
        .reset      (reset),
        .dispatch_if(dispatch_if),
        .execute_if (per_block_execute_if)
    );
    VX_result_if #(
        .data_t (fpu_result_t)
    ) per_block_result_if[BLOCK_SIZE]();
    for (genvar block_idx = 0; block_idx < BLOCK_SIZE; ++block_idx) begin : g_blocks
        wire fpu_req_valid, fpu_req_ready;
        wire fpu_rsp_valid, fpu_rsp_ready;
        wire [NUM_LANES-1:0][32-1:0] fpu_rsp_result;
        fflags_t fpu_rsp_fflags;
        wire fpu_rsp_has_fflags;
        fpu_header_t fpu_hdr, fpu_hdr_wb, fpu_hdr_store;
        always_comb begin
            fpu_hdr_store = per_block_execute_if[block_idx].data.header;
        end
        always_comb begin
            fpu_hdr_wb = fpu_hdr;
        end
        wire [TAG_WIDTH-1:0] fpu_req_tag, fpu_rsp_tag;
        wire mdata_full;
        wire [INST_FMT_BITS-1:0] fpu_fmt = per_block_execute_if[block_idx].data.op_args.fpu.fmt;
        wire [INST_FRM_BITS-1:0] fpu_frm = per_block_execute_if[block_idx].data.op_args.fpu.frm;
        wire execute_fire = per_block_execute_if[block_idx].valid && per_block_execute_if[block_idx].ready;
        wire fpu_rsp_fire = fpu_rsp_valid && fpu_rsp_ready;
        VX_index_buffer #(
            .DATAW  ($bits(fpu_header_t)),
            .SIZE   (2)
        ) tag_store (
            .clk          (clk),
            .reset        (reset),
            .acquire_en   (execute_fire),
            .write_addr   (fpu_req_tag),
            .write_data   (fpu_hdr_store),
            .read_data    (fpu_hdr),
            .read_addr    (fpu_rsp_tag),
            .release_en   (fpu_rsp_fire),
            .full         (mdata_full),
            . empty ()
        );
        wire [INST_FRM_BITS-1:0] fpu_req_frm;
    /*verilator lint_off GENUNNAMED*/  
    if (1 != 1) begin 
        if (1 != 4) begin 
            assign fpu_csr_if[block_idx].read_wid = {per_block_execute_if[block_idx].data.header.wid[NW_WIDTH-1:$clog2(1)], $clog2(1)'(block_idx)}; 
        end else begin 
            assign fpu_csr_if[block_idx].read_wid = NW_WIDTH'(block_idx); 
        end 
    end else begin 
        assign fpu_csr_if[block_idx].read_wid = per_block_execute_if[block_idx].data.header.wid; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
        assign fpu_req_frm = (per_block_execute_if[block_idx].data.op_type != INST_FPU_MISC
                           && fpu_frm == INST_FRM_DYN) ? fpu_csr_if[block_idx].read_frm : fpu_frm;
        assign fpu_req_valid = per_block_execute_if[block_idx].valid && ~mdata_full;
        assign per_block_execute_if[block_idx].ready = fpu_req_ready && ~mdata_full;
        VX_fpu_std #(
            .NUM_LANES  (NUM_LANES),
            .TAG_WIDTH  (TAG_WIDTH),
            .OUT_BUF    (PARTIAL_BW ? 1 : 3)
        ) fpu_std (
            .clk        (clk),
            .reset      (reset),
            .valid_in   (fpu_req_valid),
            .mask_in    (per_block_execute_if[block_idx].data.header.tmask),
            .op_type    (per_block_execute_if[block_idx].data.op_type),
            .fmt        (fpu_fmt),
            .frm        (fpu_req_frm),
            .dataa      (per_block_execute_if[block_idx].data.rs1_data),
            .datab      (per_block_execute_if[block_idx].data.rs2_data),
            .datac      (per_block_execute_if[block_idx].data.rs3_data),
            .tag_in     (fpu_req_tag),
            .ready_in   (fpu_req_ready),
            .valid_out  (fpu_rsp_valid),
            .result     (fpu_rsp_result),
            .has_fflags (fpu_rsp_has_fflags),
            .fflags     (fpu_rsp_fflags),
            .tag_out    (fpu_rsp_tag),
            .ready_out  (fpu_rsp_ready)
        );
        fflags_t fpu_rsp_fflags_q;
        if (PID_BITS != 0) begin : g_fflags_pid
            fflags_t fpu_rsp_fflags_r;
            always @(posedge clk) begin
                if (reset) begin
                    fpu_rsp_fflags_r <= '0;
                end else if (fpu_rsp_fire) begin
                    fpu_rsp_fflags_r <= fpu_hdr.eop ? '0 : (fpu_rsp_fflags_r | fpu_rsp_fflags);
                end
            end
            assign fpu_rsp_fflags_q = fpu_rsp_fflags_r | fpu_rsp_fflags;
        end else begin : g_fflags_no_pid
            assign fpu_rsp_fflags_q = fpu_rsp_fflags;
        end
        VX_fpu_csr_if fpu_csr_tmp_if();
        assign fpu_csr_tmp_if.write_enable = fpu_rsp_fire && fpu_hdr.eop && fpu_rsp_has_fflags;
    /*verilator lint_off GENUNNAMED*/  
    if (1 != 1) begin 
        if (1 != 4) begin 
            assign fpu_csr_tmp_if.write_wid = {fpu_hdr.wid[NW_WIDTH-1:$clog2(1)], $clog2(1)'(block_idx)}; 
        end else begin 
            assign fpu_csr_tmp_if.write_wid = NW_WIDTH'(block_idx); 
        end 
    end else begin 
        assign fpu_csr_tmp_if.write_wid = fpu_hdr.wid; 
    end 
    /*verilator lint_on GENUNNAMED*/ 
        assign fpu_csr_tmp_if.write_fflags = fpu_rsp_fflags_q;
         VX_pipe_register #(
            .DATAW  (1 + NW_WIDTH + $bits(fflags_t)),
            .RESETW (1)
        ) fpu_csr_reg (
            .clk      (clk),
            .reset    (reset),
            .enable   (1'b1),
            .data_in  ({fpu_csr_tmp_if.write_enable,        fpu_csr_tmp_if.write_wid,        fpu_csr_tmp_if.write_fflags}),
            .data_out ({fpu_csr_if[block_idx].write_enable, fpu_csr_if[block_idx].write_wid, fpu_csr_if[block_idx].write_fflags})
        );
        VX_elastic_buffer #(
            .DATAW ($bits(fpu_header_t) + (NUM_LANES * 32)),
            .SIZE  (0)
        ) rsp_buf (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (fpu_rsp_valid),
            .ready_in  (fpu_rsp_ready),
            .data_in   ({fpu_hdr_wb, fpu_rsp_result}),
            .data_out  (per_block_result_if[block_idx].data),
            .valid_out (per_block_result_if[block_idx].valid),
            .ready_out (per_block_result_if[block_idx].ready)
        );
    end
    VX_lane_gather #(
        .BLOCK_SIZE (BLOCK_SIZE),
        .NUM_LANES  (NUM_LANES),
        .OUT_BUF    (PARTIAL_BW ? 3 : 0)
    ) lane_gather (
        .clk       (clk),
        .reset     (reset),
        .result_if (per_block_result_if),
        .commit_if (commit_if)
    );
endmodule
