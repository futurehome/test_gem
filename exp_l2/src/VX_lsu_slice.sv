module VX_lsu_slice import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_execute_if     execute_if,
    VX_result_if     result_if,
    VX_lsu_sched_if  client_if
);
    localparam NUM_LANES    = 4;
    localparam PID_BITS     = $clog2(4 / NUM_LANES);
    localparam LSUQ_SIZEW   = (((8) > 1) ? $clog2(8) : 1);
    localparam REQ_ASHIFT   = $clog2(LSU_WORD_SIZE);
    localparam MEM_ASHIFT   = $clog2(64);
    localparam MEM_ADDRW    = 32 - MEM_ASHIFT;
    localparam LMEM_BLK_LSB = 14 - MEM_ASHIFT;
    localparam [MEM_ADDRW-1:0] LMEM_BLK_BASE = MEM_ADDRW'(32'(32'hFFFF0000) >> MEM_ASHIFT);
    localparam TAG_WIDTH = $bits(lsu_header_t) + INST_LSU_BITS + (NUM_LANES * REQ_ASHIFT) + LSUQ_SIZEW + 1;
    VX_result_if #(
        .data_t (lsu_result_t)
    ) result_rsp_if();
    VX_result_if #(
        .data_t (lsu_result_t)
    ) result_no_rsp_if();
    wire req_is_fence, rsp_is_fence;
    wire [NUM_LANES-1:0][32-1:0] full_addr;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_full_addr
        VX_lsu_agu lsu_agu (
            .base   (execute_if.data.rs1_data[i]),
            .stride (execute_if.data.rs2_data[i]),
            .offset (execute_if.data.op_args.lsu.offset),
            .pack   (execute_if.data.op_args.lsu.pack),
            .addr   (full_addr[i])
        );
    end
    mem_bus_attr_t [NUM_LANES-1:0] mem_req_attr_struct;
    wire [NUM_LANES-1:0][MEM_ATTR_WIDTH-1:0] mem_req_attr;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_mem_req_attr
        wire [MEM_ADDRW-1:0] block_addr = full_addr[i][MEM_ASHIFT +: MEM_ADDRW];
        wire [MEM_ADDRW-1:0] io_addr_start = MEM_ADDRW'(32'(64) >> MEM_ASHIFT);
        wire [MEM_ADDRW-1:0] io_addr_end = MEM_ADDRW'(32'(65536) >> MEM_ASHIFT);
        assign mem_req_attr_struct[i].is_flush  = req_is_fence;
        wire lane_is_om = 1'b0;
        assign mem_req_attr_struct[i].is_addr_om = 1'b0;
        assign mem_req_attr_struct[i].is_addr_io = ((block_addr >= io_addr_start) && (block_addr < io_addr_end))
                                                 || lane_is_om;
        assign mem_req_attr_struct[i].is_addr_local =
            (block_addr[MEM_ADDRW-1:LMEM_BLK_LSB] == LMEM_BLK_BASE[MEM_ADDRW-1:LMEM_BLK_LSB]);
        assign mem_req_attr_struct[i].amo = '0;
        assign mem_req_attr[i] = mem_req_attr_struct[i];
    end
    wire                            mem_req_valid;
    wire [NUM_LANES-1:0]            mem_req_mask;
    wire                            mem_req_rw;
    wire [NUM_LANES-1:0][LSU_ADDR_WIDTH-1:0] mem_req_addr;
    wire [NUM_LANES-1:0][LSU_WORD_SIZE-1:0] mem_req_byteen;
    reg  [NUM_LANES-1:0][LSU_WORD_SIZE*8-1:0] mem_req_data;
    wire [TAG_WIDTH-1:0]            mem_req_tag;
    wire                            mem_req_ready;
    wire                            mem_rsp_valid;
    wire [NUM_LANES-1:0]            mem_rsp_mask;
    wire [NUM_LANES-1:0][LSU_WORD_SIZE*8-1:0] mem_rsp_data;
    wire [TAG_WIDTH-1:0]            mem_rsp_tag;
    wire                            mem_rsp_sop;
    wire                            mem_rsp_eop;
    wire                            mem_rsp_ready;
    wire mem_req_fire = mem_req_valid && mem_req_ready;
    wire mem_rsp_fire = mem_rsp_valid && mem_rsp_ready;
    wire mem_rsp_sop_pkt, mem_rsp_eop_pkt;
    wire no_rsp_buf_valid, no_rsp_buf_ready;
    wire [LSUQ_SIZEW-1:0] pkt_waddr, pkt_raddr;
    reg fence_lock;
    assign req_is_fence = inst_lsu_is_fence(execute_if.data.op_type);
    always @(posedge clk) begin
        if (reset) begin
            fence_lock <= 0;
        end else begin
            if (mem_req_fire && req_is_fence && execute_if.data.header.eop) begin
                fence_lock <= 1;
            end
            if (mem_rsp_fire && rsp_is_fence && mem_rsp_eop_pkt) begin
                fence_lock <= 0;
            end
        end
    end
    wire req_skip = req_is_fence && ~execute_if.data.header.eop;
    wire no_rsp_buf_enable = (mem_req_rw && ~execute_if.data.header.wb) || req_skip;
    assign mem_req_valid = execute_if.valid
                        && ~req_skip
                        && ~(no_rsp_buf_enable && ~no_rsp_buf_ready)
                        && ~fence_lock;
    assign no_rsp_buf_valid = execute_if.valid
                           && no_rsp_buf_enable
                           && (req_skip || mem_req_ready)
                           && ~fence_lock;
    assign execute_if.ready = (mem_req_ready || req_skip)
                           && ~(no_rsp_buf_enable && ~no_rsp_buf_ready)
                           && ~fence_lock;
    assign mem_req_mask = execute_if.data.header.tmask;
    assign mem_req_rw = execute_if.data.op_args.lsu.is_store;
    wire [NUM_LANES-1:0][REQ_ASHIFT-1:0] req_align;
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_mem_req_addr
        assign req_align[i] = full_addr[i][REQ_ASHIFT-1:0];
        assign mem_req_addr[i] = full_addr[i][32-1:REQ_ASHIFT];
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_mem_req_byteen_w
        reg [LSU_WORD_SIZE-1:0] mem_req_byteen_w;
        always @(*) begin
            mem_req_byteen_w = '0;
            case (inst_lsu_wsize(execute_if.data.op_type))
                0: begin  
                    mem_req_byteen_w[req_align[i]] = 1'b1;
                end
                1: begin  
                    mem_req_byteen_w[{req_align[i][REQ_ASHIFT-1:1], 1'b0}] = 1'b1;
                    mem_req_byteen_w[{req_align[i][REQ_ASHIFT-1:1], 1'b1}] = 1'b1;
                end
                default : mem_req_byteen_w = {LSU_WORD_SIZE{1'b1}};
            endcase
        end
        assign mem_req_byteen[i] = mem_req_byteen_w;
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_missalign
        wire lsu_req_fire = execute_if.valid && execute_if.ready;
    end
    for (genvar i = 0; i < NUM_LANES; ++i) begin : g_mem_req_data
        always @(*) begin
            mem_req_data[i] = execute_if.data.rs2_data[i];
            case (req_align[i])
                1: mem_req_data[i][32-1:8]  = execute_if.data.rs2_data[i][32-9:0];
                2: mem_req_data[i][32-1:16] = execute_if.data.rs2_data[i][32-17:0];
                3: mem_req_data[i][32-1:24] = execute_if.data.rs2_data[i][32-25:0];
                default:;
            endcase
        end
    end
    if (PID_BITS != 0) begin : g_pid
        reg [8-1:0][PID_BITS:0] pkt_ctr;
        reg [8-1:0] pkt_sop, pkt_eop;
        wire mem_req_rd_fire     = mem_req_fire && ~mem_req_rw;
        wire mem_req_rd_sop_fire = mem_req_rd_fire && execute_if.data.header.sop;
        wire mem_req_rd_eop_fire = mem_req_rd_fire && execute_if.data.header.eop;
        wire mem_rsp_eop_fire    = mem_rsp_fire && mem_rsp_eop;
        wire mem_rsp_eop_pkt_fire= mem_rsp_fire && mem_rsp_eop_pkt;
        wire full;
        VX_allocator #(
            .SIZE (8)
        ) pkt_allocator (
            .clk        (clk),
            .reset      (reset),
            .acquire_en (mem_req_rd_eop_fire),
            .acquire_addr(pkt_waddr),
            .release_en (mem_rsp_eop_pkt_fire),
            .release_addr(pkt_raddr),
            . empty (),
            .full       (full)
        );
        wire rw_collision = mem_req_rd_fire && mem_rsp_eop_fire && (pkt_raddr == pkt_waddr);
        always @(posedge clk) begin
            if (reset) begin
                pkt_ctr <= '0;
                pkt_sop <= '0;
                pkt_eop <= '0;
            end else begin
                if (mem_req_rd_sop_fire) begin
                    pkt_sop[pkt_waddr] <= 1;
                end
                if (mem_req_rd_eop_fire) begin
                    pkt_eop[pkt_waddr] <= 1;
                end
                if (mem_rsp_fire) begin
                    pkt_sop[pkt_raddr] <= 0;
                end
                if (mem_rsp_eop_pkt_fire) begin
                    pkt_eop[pkt_raddr] <= 0;
                end
                if (~rw_collision) begin
                    if (mem_req_rd_fire) begin
                        pkt_ctr[pkt_waddr] <= pkt_ctr[pkt_waddr] + PID_BITS'(1);
                    end
                    if (mem_rsp_eop_fire) begin
                        pkt_ctr[pkt_raddr] <= pkt_ctr[pkt_raddr] - PID_BITS'(1);
                    end
                end
            end
        end
        assign mem_rsp_sop_pkt = pkt_sop[pkt_raddr];
        assign mem_rsp_eop_pkt = mem_rsp_eop && pkt_eop[pkt_raddr] && (pkt_ctr[pkt_raddr] == 1);
    end else begin : g_no_pid
        assign pkt_waddr = 0;
        assign mem_rsp_sop_pkt = mem_rsp_sop;
        assign mem_rsp_eop_pkt = mem_rsp_eop;
    end
    assign mem_req_tag = {
        execute_if.data.header,
        execute_if.data.op_type,
        req_align,
        pkt_waddr,
        req_is_fence
    };
    assign client_if.req_valid       = mem_req_valid;
    assign client_if.req_data.rw     = mem_req_rw;
    assign client_if.req_data.mask   = mem_req_mask;
    assign client_if.req_data.byteen = mem_req_byteen;
    assign client_if.req_data.addr   = mem_req_addr;
    assign client_if.req_data.attr   = mem_req_attr;
    assign client_if.req_data.data   = mem_req_data;
    assign client_if.req_data.tag    = mem_req_tag;
    assign mem_req_ready             = client_if.req_ready;
    assign mem_rsp_valid             = client_if.rsp_valid;
    assign mem_rsp_mask              = client_if.rsp_data.mask;
    assign mem_rsp_data              = client_if.rsp_data.data;
    assign mem_rsp_tag               = client_if.rsp_data.tag;
    assign mem_rsp_sop               = client_if.rsp_data.sop;
    assign mem_rsp_eop               = client_if.rsp_data.eop;
    assign client_if.rsp_ready       = mem_rsp_ready;
    lsu_header_t rsp_hdr;
    wire [INST_LSU_BITS-1:0] rsp_op_type;
    wire [NUM_LANES-1:0][REQ_ASHIFT-1:0] rsp_align;
    assign {
        rsp_hdr,
        rsp_op_type,
        rsp_align,
        pkt_raddr,
        rsp_is_fence
    } = mem_rsp_tag;
    reg [NUM_LANES-1:0][32-1:0] rsp_data;
    wire rsp_is_float = (get_reg_type(rsp_hdr.rd) == REG_TYPE_F);
    for (genvar i = 0; i < NUM_LANES; i++) begin : g_rsp_data
        wire [31:0] rsp_data32 = mem_rsp_data[i];
        wire [15:0] rsp_data16 = rsp_align[i][1] ? rsp_data32[31:16] : rsp_data32[15:0];
        wire [7:0]  rsp_data8  = rsp_align[i][0] ? rsp_data16[15:8] : rsp_data16[7:0];
        always @(*) begin
            case (inst_lsu_fmt(rsp_op_type))
            LSU_FMT_B:  rsp_data[i] = 32'(signed'(rsp_data8));
            LSU_FMT_H:  rsp_data[i] = 32'(signed'(rsp_data16));
            LSU_FMT_BU: rsp_data[i] = 32'(unsigned'(rsp_data8));
            LSU_FMT_HU: rsp_data[i] = 32'(unsigned'(rsp_data16));
            LSU_FMT_W:  rsp_data[i] = 32'(signed'(rsp_data32));
            default: rsp_data[i] = 'x;
            endcase
        end
    end
    lsu_header_t rsp_hdr2;
    always @(*) begin
        rsp_hdr2 = rsp_hdr;
        rsp_hdr2.tmask = mem_rsp_mask;
        rsp_hdr2.sop = mem_rsp_sop_pkt;
        rsp_hdr2.eop = mem_rsp_eop_pkt;
    end
    VX_elastic_buffer #(
        .DATAW ($bits(lsu_result_t)),
        .SIZE  (2)
    ) rsp_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (mem_rsp_valid),
        .ready_in  (mem_rsp_ready),
        .data_in   ({rsp_hdr2, rsp_data}),
        .data_out  (result_rsp_if.data),
        .valid_out (result_rsp_if.valid),
        .ready_out (result_rsp_if.ready)
    );
    VX_elastic_buffer #(
        .DATAW ($bits(lsu_header_t)),
        .SIZE  (2)
    ) no_rsp_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (no_rsp_buf_valid),
        .ready_in  (no_rsp_buf_ready),
        .data_in   (execute_if.data.header),
        .data_out  (result_no_rsp_if.data.header),
        .valid_out (result_no_rsp_if.valid),
        .ready_out (result_no_rsp_if.ready)
    );
    assign result_no_rsp_if.data.data = result_rsp_if.data.data;  
    VX_stream_arb #(
        .NUM_INPUTS (2),
        .DATAW      ($bits(lsu_result_t)),
        .ARBITER    ("P"),  
        .OUT_BUF    (3)
    ) rsp_arb (
        .clk       (clk),
        .reset     (reset),
        .valid_in  ({result_no_rsp_if.valid, result_rsp_if.valid}),
        .ready_in  ({result_no_rsp_if.ready, result_rsp_if.ready}),
        .data_in   ({result_no_rsp_if.data, result_rsp_if.data}),
        .data_out  (result_if.data),
        .valid_out (result_if.valid),
        .ready_out (result_if.ready),
        . sel_out ()
    );
endmodule
