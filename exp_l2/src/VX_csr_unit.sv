module VX_csr_unit import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0,
    parameter NUM_LANES = 1
) (
    input wire                  clk,
    input wire                  reset,
    VX_fpu_csr_if         fpu_csr_if [1],
    VX_sched_csr_if       sched_csr_if,
    VX_dcr_csr_if         dcr_csr_if,
    VX_execute_if         execute_if,
    VX_result_if         result_if
);
    localparam PID_BITS = $clog2(4 / NUM_LANES);
    localparam LANE_BITS = $clog2(NUM_LANES);
    wire [12-1:0] csr_addr = execute_if.data.op_args.csr.addr;
    wire [RV_REGS_BITS-1:0] csr_imm = execute_if.data.op_args.csr.imm5;
    localparam CTA_READ_LATENCY = 2'd1;
    reg [1:0] cta_read_wait_r;
    always_ff @(posedge clk) begin
        if (reset) begin
            cta_read_wait_r <= 2'd0;
        end else if (execute_if.valid && execute_if.ready) begin
            cta_read_wait_r <= 2'd0;         
        end else if (execute_if.valid) begin
            if (cta_read_wait_r != CTA_READ_LATENCY)
                cta_read_wait_r <= cta_read_wait_r + 2'd1;
        end else begin
            cta_read_wait_r <= 2'd0;
        end
    end
    wire csr_req_ready;
    wire cta_read_done = (cta_read_wait_r == CTA_READ_LATENCY);
    wire csr_req_valid = execute_if.valid && cta_read_done;
    wire csr_req_fire  = csr_req_valid && csr_req_ready;
    assign execute_if.ready = csr_req_ready && cta_read_done;
    wire [NUM_LANES-1:0][32-1:0] rs1_data;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_rs1_data
        assign rs1_data[i] = execute_if.data.rs1_data[i];
    end
    wire [32-1:0] rs1_first;
    if (NUM_LANES > 1) begin : g_rs1_first
        wire [(((NUM_LANES) > 1) ? $clog2(NUM_LANES) : 1)-1:0] first_lane;
        VX_priority_encoder #(
            .N       (NUM_LANES),
            .REVERSE (0)
        ) first_lane_sel (
            .data_in    (execute_if.data.header.tmask),
            .index_out  (first_lane),
            . onehot_out (),
            . valid_out ()
        );
        assign rs1_first = rs1_data[first_lane];
    end else begin : g_rs1_first_0
        assign rs1_first = rs1_data[0];
    end
    wire [32-1:0] csr_req_src = execute_if.data.op_args.csr.use_imm ? 32'(csr_imm) : rs1_first;
    wire [32-1:0] csr_scalar_data, dcr_read_data;
    assign dcr_csr_if.ready = 1'b1;
    assign dcr_csr_if.value = VX_DCR_DATA_WIDTH'(dcr_read_data);
    VX_csr_data #(
        .INSTANCE_ID (INSTANCE_ID),
        .CORE_ID     (CORE_ID)
    ) csr_data (
        .clk            (clk),
        .reset          (reset),
        .sched_csr_if   (sched_csr_if),
        .fpu_csr_if     (fpu_csr_if),
        .req_fire       (csr_req_fire),
        .req_uuid       (execute_if.data.header.uuid),
        .req_wid        (execute_if.data.header.wid),
        .req_cta_id     (execute_if.data.header.cta_id),
        .req_addr       (csr_addr),
        .req_op         (execute_if.data.op_type),
        .req_src        (csr_req_src),
        .read_data      (csr_scalar_data),
        .dcr_mpm_class  (dcr_csr_if.mpm_class),
        .dcr_addr       (dcr_csr_if.addr),
        .dcr_data       (dcr_read_data)
    );
    wire [32-1:0] wtid_base = (PID_BITS != 0) ? 32'(execute_if.data.header.pid * NUM_LANES) : '0;
    wire [32-1:0] gtid_base = (32'(CORE_ID) << (NW_BITS + NT_BITS))
                                      + (32'(execute_if.data.header.wid) << NT_BITS)
                                      + wtid_base;
    wire is_wtid_w    = (csr_addr == 12'hCC0);
    wire is_gtid_w    = (csr_addr == 12'hF14);
    wire is_cta_x_w   = (csr_addr == 12'hCD3);
    wire is_cta_y_w   = (csr_addr == 12'hCD4);
    wire is_cta_z_w   = (csr_addr == 12'hCD5);
    wire is_frag_pos_w = 1'b0;
    wire is_frag_pid_w = 1'b0;
    wire [32-1:0] tid_base_w = is_gtid_w ? gtid_base : wtid_base;
    reg is_tid_r, is_cta_x_r, is_cta_y_r, is_cta_z_r, is_frag_pos_r, is_frag_pid_r;
    reg [32-1:0] tid_base_r;
    always @(posedge clk) begin
        is_tid_r      <= is_wtid_w || is_gtid_w;
        is_cta_x_r    <= is_cta_x_w;
        is_cta_y_r    <= is_cta_y_w;
        is_cta_z_r    <= is_cta_z_w;
        is_frag_pos_r <= is_frag_pos_w;
        is_frag_pid_r <= is_frag_pid_w;
        tid_base_r    <= tid_base_w;
    end
    wire [NUM_LANES-1:0][32-1:0] lane_tid;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_lane_tid
        if ((((NUM_LANES) != 0) && (0 == ((NUM_LANES) & ((NUM_LANES) - 1)))) && LANE_BITS != 0) begin : g_concat
            assign lane_tid[i] = {tid_base_r[32-1:LANE_BITS], LANE_BITS'(i)};
        end else begin : g_add
            assign lane_tid[i] = tid_base_r + 32'(i);
        end
    end
    wire [NUM_LANES-1:0][32-1:0] cta_tid_x, cta_tid_y, cta_tid_z;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_cta_tid
        wire [NT_WIDTH-1:0] lane_idx = (PID_BITS != 0)
            ? NT_WIDTH'(execute_if.data.header.pid * NUM_LANES + i)
            : NT_WIDTH'(i);
        wire [2:0][CTA_TID_WIDTH-1:0] tid =
            sched_csr_if.cta_lane[lane_idx][0 +: CTA_TID_LANE_BITS];
        assign cta_tid_x[i] = 32'(tid[0]);
        assign cta_tid_y[i] = 32'(tid[1]);
        assign cta_tid_z[i] = 32'(tid[2]);
    end
    wire [NUM_LANES-1:0][32-1:0] lane_frag;
    assign lane_frag = '0;
    wire [NUM_LANES-1:0][32-1:0] csr_read_data;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_read_data
        assign csr_read_data[i] = csr_scalar_data
                                | (is_tid_r   ? lane_tid[i]  : '0)
                                | (is_cta_x_r ? cta_tid_x[i] : '0)
                                | (is_cta_y_r ? cta_tid_y[i] : '0)
                                | (is_cta_z_r ? cta_tid_z[i] : '0)
                                | lane_frag[i];
    end
    VX_elastic_buffer #(
        .DATAW ($bits(sfu_result_t)),
        .SIZE  (2)
    ) rsp_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (csr_req_valid),
        .ready_in  (csr_req_ready),
        .data_in   ({execute_if.data.header, csr_read_data}),
        .data_out  (result_if.data),
        .valid_out (result_if.valid),
        .ready_out (result_if.ready)
    );
endmodule
