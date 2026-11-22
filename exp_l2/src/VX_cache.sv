module VX_cache import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID   = "",
    parameter NUM_REQS              = 4,       
    parameter MEM_PORTS             = 1,       
    parameter CACHE_SIZE            = 32768,   
    parameter LINE_SIZE             = 64,      
    parameter NUM_BANKS             = 4,       
    parameter NUM_WAYS              = 4,       
    parameter WORD_SIZE             = 16,      
    parameter SECTOR_SIZE           = LINE_SIZE,  
    parameter CRSQ_SIZE             = 0,       
    parameter MSHR_SIZE             = 16,      
    parameter MRSQ_SIZE             = 4,       
    parameter MREQ_SIZE             = 0,       
    parameter LATENCY               = 2,       
    parameter WRITE_ENABLE          = 1,       
    parameter WRITEBACK             = 0,       
    parameter DIRTY_BYTES           = 0,       
    parameter REPL_POLICY           = 1,  
    parameter TAG_WIDTH             = UUID_WIDTH + 1,  
    parameter CORE_OUT_BUF          = 3,       
    parameter MEM_OUT_BUF           = 3,
    parameter IS_LLC                = 0,       
    parameter AMO_ENABLE            = 0        
 ) (
    input wire clk,
    input wire reset,
    VX_mem_bus_if     core_bus_if [NUM_REQS],
    VX_mem_bus_if    mem_bus_if [MEM_PORTS]
);
    localparam REQ_SEL_WIDTH   = ((($clog2(NUM_REQS)) > 0) ? ($clog2(NUM_REQS)) : 1);
    localparam WORD_SEL_WIDTH  = ((($clog2((LINE_SIZE / WORD_SIZE))) > 0) ? ($clog2((LINE_SIZE / WORD_SIZE))) : 1);
    localparam MSHR_ADDR_WIDTH = (((MSHR_SIZE) > 1) ? $clog2(MSHR_SIZE) : 1);
    localparam MEM_TAG_WIDTH   = 
        (UUID_WIDTH + $clog2(MSHR_SIZE) + $clog2(((NUM_BANKS + MEM_PORTS - 1) / (MEM_PORTS))));
    localparam WORDS_PER_LINE  = LINE_SIZE / WORD_SIZE;
    localparam WORD_WIDTH      = WORD_SIZE * 8;
    localparam WORD_SEL_BITS   = $clog2(WORDS_PER_LINE);
    localparam BANK_SEL_BITS   = $clog2(NUM_BANKS);
    localparam BANK_SEL_WIDTH  = (((BANK_SEL_BITS) > 0) ? (BANK_SEL_BITS) : 1);
    localparam LINE_ADDR_WIDTH = ((32-$clog2(WORD_SIZE)) - BANK_SEL_BITS - WORD_SEL_BITS);
    localparam CORE_REQ_DATAW  = LINE_ADDR_WIDTH + 1 + WORD_SEL_WIDTH + WORD_SIZE + WORD_WIDTH + TAG_WIDTH + (((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1);
    localparam CORE_RSP_DATAW  = WORD_WIDTH + TAG_WIDTH;
    localparam BANK_MEM_TAG_WIDTH = UUID_WIDTH + MSHR_ADDR_WIDTH;
    localparam MEM_REQ_DATAW   = (((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS)) + 1 + SECTOR_SIZE + (8 * SECTOR_SIZE) + BANK_MEM_TAG_WIDTH + (((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1));
    localparam MEM_RSP_DATAW   = (8 * SECTOR_SIZE) + MEM_TAG_WIDTH;
    localparam MEM_PORTS_SEL_BITS = $clog2(MEM_PORTS);
    localparam MEM_PORTS_SEL_WIDTH = (((MEM_PORTS_SEL_BITS) > 0) ? (MEM_PORTS_SEL_BITS) : 1);
    localparam MEM_ARB_SEL_BITS = $clog2(((NUM_BANKS + MEM_PORTS - 1) / (MEM_PORTS)));
    localparam REQ_XBAR_BUF    = (NUM_REQS > 2) ? 2 : 0;
    localparam CORE_RSP_BUF_ENABLE = (NUM_BANKS != 1) || (NUM_REQS != 1);
    localparam MEM_REQ_BUF_ENABLE = (NUM_BANKS != 1);
    VX_mem_bus_if #(
        .DATA_SIZE (WORD_SIZE),
        .TAG_WIDTH (TAG_WIDTH)
    ) core_bus2_if[NUM_REQS]();
    wire [NUM_BANKS-1:0] per_bank_flush_begin;
    wire [(((UUID_WIDTH) > 0) ? (UUID_WIDTH) : 1)-1:0] flush_uuid;
    wire [NUM_BANKS-1:0] per_bank_flush_end;
    wire [NUM_BANKS-1:0] per_bank_core_req_fire;
    VX_cache_init #(
        .NUM_REQS  (NUM_REQS),
        .NUM_BANKS (NUM_BANKS),
        .TAG_WIDTH (TAG_WIDTH),
        .BANK_SEL_LATENCY ((((REQ_XBAR_BUF & 7) < 2) ? (REQ_XBAR_BUF & 7) : ((REQ_XBAR_BUF & 7) - 2)))  
    ) cache_init (
        .clk             (clk),
        .reset           (reset),
        .core_bus_in_if  (core_bus_if),
        .core_bus_out_if (core_bus2_if),
        .bank_req_fire   (per_bank_core_req_fire),
        .flush_begin     (per_bank_flush_begin),
        .flush_uuid      (flush_uuid),
        .flush_end       (per_bank_flush_end)
    );
    VX_mem_bus_if #(
        .DATA_SIZE (SECTOR_SIZE),
        .TAG_WIDTH (MEM_TAG_WIDTH)
    ) mem_bus_tmp_if[MEM_PORTS]();
    wire [MEM_PORTS-1:0]                    mem_rsp_queue_valid;
    wire [MEM_PORTS-1:0][MEM_RSP_DATAW-1:0] mem_rsp_queue_data;
    wire [MEM_PORTS-1:0]                    mem_rsp_queue_ready;
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_rsp_queue
        VX_elastic_buffer #(
            .DATAW   (MEM_RSP_DATAW),
            .SIZE    (MRSQ_SIZE),
            .OUT_REG (MRSQ_SIZE > 2)
        ) mem_rsp_queue (
            .clk        (clk),
            .reset      (reset),
            .valid_in   (mem_bus_tmp_if[i].rsp_valid),
            .data_in    (mem_bus_tmp_if[i].rsp_data),
            .ready_in   (mem_bus_tmp_if[i].rsp_ready),
            .valid_out  (mem_rsp_queue_valid[i]),
            .data_out   (mem_rsp_queue_data[i]),
            .ready_out  (mem_rsp_queue_ready[i])
        );
    end
    wire [MEM_PORTS-1:0][MEM_RSP_DATAW-MEM_ARB_SEL_BITS-1:0] mem_rsp_queue_data_s;
    wire [MEM_PORTS-1:0][BANK_SEL_WIDTH-1:0] mem_rsp_queue_sel;
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_rsp_queue_data_s
        wire [BANK_MEM_TAG_WIDTH-1:0] mem_rsp_tag_s = mem_rsp_queue_data[i][MEM_TAG_WIDTH-1:MEM_ARB_SEL_BITS];
        wire [(8 * SECTOR_SIZE)-1:0] mem_rsp_data_s = mem_rsp_queue_data[i][MEM_RSP_DATAW-1:MEM_TAG_WIDTH];
        assign mem_rsp_queue_data_s[i] = {mem_rsp_data_s, mem_rsp_tag_s};
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_rsp_queue_sel
        if (NUM_BANKS > 1) begin : g_multibanks
            if (NUM_BANKS != MEM_PORTS) begin : g_arb_sel
                VX_bits_concat #(
                    .L (MEM_ARB_SEL_BITS),
                    .R (MEM_PORTS_SEL_BITS)
                ) mem_rsp_sel_concat (
                    .left_in  (mem_rsp_queue_data[i][MEM_ARB_SEL_BITS-1:0]),
                    .right_in (MEM_PORTS_SEL_WIDTH'(i)),
                    .data_out (mem_rsp_queue_sel[i])
                );
            end else begin : g_no_arb_sel
                assign mem_rsp_queue_sel[i] = MEM_PORTS_SEL_WIDTH'(i);
            end
        end else begin : g_singlebank
            assign mem_rsp_queue_sel[i] = 0;
        end
    end
    wire [NUM_BANKS-1:0] per_bank_mem_rsp_valid;
    wire [NUM_BANKS-1:0][MEM_RSP_DATAW-MEM_ARB_SEL_BITS-1:0] per_bank_mem_rsp_pdata;
    wire [NUM_BANKS-1:0] per_bank_mem_rsp_ready;
    VX_stream_omega #(
        .NUM_INPUTS  (MEM_PORTS),
        .NUM_OUTPUTS (NUM_BANKS),
        .DATAW       (MEM_RSP_DATAW-MEM_ARB_SEL_BITS),
        .ARBITER     ("R"),
        .OUT_BUF     (2)
    ) mem_rsp_xbar (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (mem_rsp_queue_valid),
        .data_in   (mem_rsp_queue_data_s),
        .sel_in    (mem_rsp_queue_sel),
        .ready_in  (mem_rsp_queue_ready),
        .valid_out (per_bank_mem_rsp_valid),
        .data_out  (per_bank_mem_rsp_pdata),
        . sel_out (),
        .ready_out (per_bank_mem_rsp_ready),
        . collisions ()
    );
    wire [NUM_BANKS-1:0][(8 * SECTOR_SIZE)-1:0] per_bank_mem_rsp_data;
    wire [NUM_BANKS-1:0][BANK_MEM_TAG_WIDTH-1:0] per_bank_mem_rsp_tag;
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_mem_rsp_data
        assign {
            per_bank_mem_rsp_data[i],
            per_bank_mem_rsp_tag[i]
        } = per_bank_mem_rsp_pdata[i];
    end
    wire [NUM_BANKS-1:0]                        per_bank_core_req_valid;
    wire [NUM_BANKS-1:0][((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] per_bank_core_req_addr;
    wire [NUM_BANKS-1:0]                        per_bank_core_req_rw;
    wire [NUM_BANKS-1:0][WORD_SEL_WIDTH-1:0]    per_bank_core_req_wsel;
    wire [NUM_BANKS-1:0][WORD_SIZE-1:0]         per_bank_core_req_byteen;
    wire [NUM_BANKS-1:0][(8 * WORD_SIZE)-1:0]    per_bank_core_req_data;
    wire [NUM_BANKS-1:0][TAG_WIDTH-1:0]         per_bank_core_req_tag;
    wire [NUM_BANKS-1:0][REQ_SEL_WIDTH-1:0]     per_bank_core_req_idx;
    wire [NUM_BANKS-1:0][(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0]  per_bank_core_req_attr;
    wire [NUM_BANKS-1:0]                        per_bank_core_req_ready;
    wire [NUM_BANKS-1:0]                        per_bank_core_rsp_valid;
    wire [NUM_BANKS-1:0][(8 * WORD_SIZE)-1:0]    per_bank_core_rsp_data;
    wire [NUM_BANKS-1:0][TAG_WIDTH-1:0]         per_bank_core_rsp_tag;
    wire [NUM_BANKS-1:0][REQ_SEL_WIDTH-1:0]     per_bank_core_rsp_idx;
    wire [NUM_BANKS-1:0]                        per_bank_core_rsp_ready;
    wire [NUM_BANKS-1:0]                        per_bank_mem_req_valid;
    wire [NUM_BANKS-1:0][((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1:0] per_bank_mem_req_addr;
    wire [NUM_BANKS-1:0]                        per_bank_mem_req_rw;
    wire [NUM_BANKS-1:0][SECTOR_SIZE-1:0]       per_bank_mem_req_byteen;
    wire [NUM_BANKS-1:0][(8 * SECTOR_SIZE)-1:0]  per_bank_mem_req_data;
    wire [NUM_BANKS-1:0][BANK_MEM_TAG_WIDTH-1:0] per_bank_mem_req_tag;
    wire [NUM_BANKS-1:0][(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0]  per_bank_mem_req_attr;
    wire [NUM_BANKS-1:0]                        per_bank_mem_req_ready;
    wire [NUM_REQS-1:0]                      core_req_valid;
    wire [NUM_REQS-1:0][(32-$clog2(WORD_SIZE))-1:0] core_req_addr;
    wire [NUM_REQS-1:0]                      core_req_rw;
    wire [NUM_REQS-1:0][WORD_SIZE-1:0]       core_req_byteen;
    wire [NUM_REQS-1:0][(8 * WORD_SIZE)-1:0]  core_req_data;
    wire [NUM_REQS-1:0][TAG_WIDTH-1:0]       core_req_tag;
    wire [NUM_REQS-1:0][(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0] core_req_attr;
    wire [NUM_REQS-1:0]                      core_req_ready;
    wire [NUM_REQS-1:0][LINE_ADDR_WIDTH-1:0] core_req_line_addr;
    wire [NUM_REQS-1:0][BANK_SEL_WIDTH-1:0]  core_req_bid;
    wire [NUM_REQS-1:0][WORD_SEL_WIDTH-1:0]  core_req_wsel;
    wire [NUM_REQS-1:0][CORE_REQ_DATAW-1:0]  core_req_data_in;
    wire [NUM_BANKS-1:0][CORE_REQ_DATAW-1:0] core_req_data_out;
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_req
        assign core_req_valid[i]  = core_bus2_if[i].req_valid;
        assign core_req_rw[i]     = core_bus2_if[i].req_data.rw;
        assign core_req_byteen[i] = core_bus2_if[i].req_data.byteen;
        assign core_req_addr[i]   = core_bus2_if[i].req_data.addr;
        assign core_req_data[i]   = core_bus2_if[i].req_data.data;
        assign core_req_tag[i]    = core_bus2_if[i].req_data.tag;
        assign core_req_attr[i]  = (((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)'(core_bus2_if[i].req_data.attr);
        assign core_bus2_if[i].req_ready = core_req_ready[i];
    end
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_req_wsel
        if (WORDS_PER_LINE > 1) begin : g_wsel
            assign core_req_wsel[i] = core_req_addr[i][0 +: WORD_SEL_BITS];
        end else begin : g_no_wsel
            assign core_req_wsel[i] = '0;
        end
    end
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_req_line_addr
        assign core_req_line_addr[i] = core_req_addr[i][(BANK_SEL_BITS + WORD_SEL_BITS) +: LINE_ADDR_WIDTH];
    end
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_req_bid
        if (NUM_BANKS > 1) begin : g_multibanks
            assign core_req_bid[i] = core_req_addr[i][WORD_SEL_BITS +: BANK_SEL_BITS];
        end else begin : g_singlebank
            assign core_req_bid[i] = '0;
        end
    end
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_req_data_in
        assign core_req_data_in[i] = {
            core_req_line_addr[i],
            core_req_rw[i],
            core_req_wsel[i],
            core_req_byteen[i],
            core_req_data[i],
            core_req_tag[i],
            core_req_attr[i]
        };
    end
    assign per_bank_core_req_fire = per_bank_core_req_valid & per_bank_mem_req_ready;
    VX_stream_xbar #(
        .NUM_INPUTS  (NUM_REQS),
        .NUM_OUTPUTS (NUM_BANKS),
        .DATAW       (CORE_REQ_DATAW),
        .PERF_CTR_BITS (PERF_CTR_BITS),
        .ARBITER     ("R"),
        .OUT_BUF     (REQ_XBAR_BUF)
    ) core_req_xbar (
        .clk       (clk),
        .reset     (reset),
        . collisions (),
        .valid_in  (core_req_valid),
        .data_in   (core_req_data_in),
        .sel_in    (core_req_bid),
        .ready_in  (core_req_ready),
        .valid_out (per_bank_core_req_valid),
        .data_out  (core_req_data_out),
        .sel_out   (per_bank_core_req_idx),
        .ready_out (per_bank_core_req_ready)
    );
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_core_req_data_out
        assign {
            per_bank_core_req_addr[i],
            per_bank_core_req_rw[i],
            per_bank_core_req_wsel[i],
            per_bank_core_req_byteen[i],
            per_bank_core_req_data[i],
            per_bank_core_req_tag[i],
            per_bank_core_req_attr[i]
        } = core_req_data_out[i];
    end
    for (genvar bank_id = 0; bank_id < NUM_BANKS; ++bank_id) begin : g_banks
        VX_cache_bank #(
            .BANK_ID      (bank_id),
            .INSTANCE_ID  (""),
            .CACHE_SIZE   (CACHE_SIZE),
            .LINE_SIZE    (LINE_SIZE),
            .NUM_BANKS    (NUM_BANKS),
            .NUM_WAYS     (NUM_WAYS),
            .WORD_SIZE    (WORD_SIZE),
            .SECTOR_SIZE  (SECTOR_SIZE),
            .NUM_REQS     (NUM_REQS),
            .WRITE_ENABLE (WRITE_ENABLE),
            .WRITEBACK    (WRITEBACK),
            .DIRTY_BYTES  (DIRTY_BYTES),
            .REPL_POLICY  (REPL_POLICY),
            .CRSQ_SIZE    (CRSQ_SIZE),
            .MSHR_SIZE    (MSHR_SIZE),
            .MRSQ_SIZE    (MRSQ_SIZE),
            .MREQ_SIZE    (MREQ_SIZE),
            .LATENCY      (LATENCY),
            .TAG_WIDTH    (TAG_WIDTH),
            .CORE_OUT_BUF (CORE_RSP_BUF_ENABLE ? 3 : 0),
            .MEM_OUT_BUF  (MEM_REQ_BUF_ENABLE ? 3 : 0),
            .IS_LLC       (IS_LLC),
            .AMO_ENABLE   (AMO_ENABLE)
        ) bank (
            .clk                (clk),
            .reset              (reset),
            .core_req_valid     (per_bank_core_req_valid[bank_id]),
            .core_req_addr      (per_bank_core_req_addr[bank_id]),
            .core_req_rw        (per_bank_core_req_rw[bank_id]),
            .core_req_wsel      (per_bank_core_req_wsel[bank_id]),
            .core_req_byteen    (per_bank_core_req_byteen[bank_id]),
            .core_req_data      (per_bank_core_req_data[bank_id]),
            .core_req_tag       (per_bank_core_req_tag[bank_id]),
            .core_req_idx       (per_bank_core_req_idx[bank_id]),
            .core_req_attr      (per_bank_core_req_attr[bank_id]),
            .core_req_ready     (per_bank_core_req_ready[bank_id]),
            .core_rsp_valid     (per_bank_core_rsp_valid[bank_id]),
            .core_rsp_data      (per_bank_core_rsp_data[bank_id]),
            .core_rsp_tag       (per_bank_core_rsp_tag[bank_id]),
            .core_rsp_idx       (per_bank_core_rsp_idx[bank_id]),
            .core_rsp_ready     (per_bank_core_rsp_ready[bank_id]),
            .mem_req_valid      (per_bank_mem_req_valid[bank_id]),
            .mem_req_addr       (per_bank_mem_req_addr[bank_id]),
            .mem_req_rw         (per_bank_mem_req_rw[bank_id]),
            .mem_req_byteen     (per_bank_mem_req_byteen[bank_id]),
            .mem_req_data       (per_bank_mem_req_data[bank_id]),
            .mem_req_tag        (per_bank_mem_req_tag[bank_id]),
            .mem_req_attr      (per_bank_mem_req_attr[bank_id]),
            .mem_req_ready      (per_bank_mem_req_ready[bank_id]),
            .mem_rsp_valid      (per_bank_mem_rsp_valid[bank_id]),
            .mem_rsp_data       (per_bank_mem_rsp_data[bank_id]),
            .mem_rsp_tag        (per_bank_mem_rsp_tag[bank_id]),
            .mem_rsp_ready      (per_bank_mem_rsp_ready[bank_id]),
            .flush_begin        (per_bank_flush_begin[bank_id]),
            .flush_uuid         (flush_uuid),
            .flush_end          (per_bank_flush_end[bank_id])
        );
    end
    wire [NUM_REQS-1:0]                  core_rsp_valid;
    wire [NUM_REQS-1:0][CORE_RSP_DATAW-1:0] core_rsp_pdata;
    wire [NUM_REQS-1:0]                  core_rsp_ready;
    wire [NUM_BANKS-1:0][CORE_RSP_DATAW-1:0] per_bank_core_rsp_pdata;
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_core_rsp_pdata
        assign per_bank_core_rsp_pdata[i] = {per_bank_core_rsp_data[i], per_bank_core_rsp_tag[i]};
    end
    VX_stream_omega #(
        .NUM_INPUTS  (NUM_BANKS),
        .NUM_OUTPUTS (NUM_REQS),
        .DATAW       (CORE_RSP_DATAW),
        .ARBITER     ("R"),
        .OUT_BUF     (CORE_OUT_BUF)
    ) core_rsp_xbar (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (per_bank_core_rsp_valid),
        .data_in   (per_bank_core_rsp_pdata),
        .sel_in    (per_bank_core_rsp_idx),
        .ready_in  (per_bank_core_rsp_ready),
        .valid_out (core_rsp_valid),
        .data_out  (core_rsp_pdata),
        . sel_out (),
        .ready_out (core_rsp_ready),
        . collisions ()
    );
    for (genvar i = 0; i < NUM_REQS; ++i) begin : g_core_rsp
        assign core_bus2_if[i].rsp_valid = core_rsp_valid[i];
        assign {core_bus2_if[i].rsp_data.data, core_bus2_if[i].rsp_data.tag} = core_rsp_pdata[i];
        assign core_rsp_ready[i] = core_bus2_if[i].rsp_ready;
    end
    wire [NUM_BANKS-1:0][MEM_REQ_DATAW-1:0] per_bank_mem_req_pdata;
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_mem_req_pdata
        assign per_bank_mem_req_pdata[i] = {
            per_bank_mem_req_addr[i],
            per_bank_mem_req_rw[i],
            per_bank_mem_req_byteen[i],
            per_bank_mem_req_data[i],
            per_bank_mem_req_tag[i],
            per_bank_mem_req_attr[i]
        };
    end
    wire [NUM_BANKS-1:0][MEM_PORTS_SEL_WIDTH-1:0] per_bank_mem_req_bid;
    for (genvar i = 0; i < NUM_BANKS; ++i) begin : g_per_bank_mem_req_bid
        if (MEM_PORTS > 1) begin : g_multiports
            assign per_bank_mem_req_bid[i] = MEM_PORTS_SEL_WIDTH'(i[MEM_PORTS_SEL_BITS-1:0]);
        end else begin : g_singleport
            assign per_bank_mem_req_bid[i] = 0;
        end
    end
    wire [MEM_PORTS-1:0][MEM_REQ_DATAW-1:0] mem_req_pdata;
    wire [MEM_PORTS-1:0]                    mem_req_tmp_valid;
    wire [MEM_PORTS-1:0][((((((NUM_BANKS) > 1) ? $clog2(NUM_BANKS) : 1)) > 0) ? ((((NUM_BANKS) > 1) ? $clog2(NUM_BANKS) : 1)) : 1)-1:0] mem_req_tmp_idx;
    wire [MEM_PORTS-1:0]                    mem_req_tmp_ready;
    VX_stream_omega #(
        .NUM_INPUTS  (NUM_BANKS),
        .NUM_OUTPUTS (MEM_PORTS),
        .DATAW       (MEM_REQ_DATAW),
        .ARBITER     ("R"),
        .OUT_BUF     (MEM_OUT_BUF)
    ) mem_req_xbar (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (per_bank_mem_req_valid),
        .data_in   (per_bank_mem_req_pdata),
        .sel_in    (per_bank_mem_req_bid),
        .ready_in  (per_bank_mem_req_ready),
        .valid_out (mem_req_tmp_valid),
        .data_out  (mem_req_pdata),
        .sel_out   (mem_req_tmp_idx),
        .ready_out (mem_req_tmp_ready),
        . collisions ()
    );
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_tmp_if
        wire                            mem_req_rw_w;
        wire [((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1:0] mem_req_addr_w;
        wire [SECTOR_SIZE-1:0]          mem_req_byteen_w;
        wire [(8 * SECTOR_SIZE)-1:0]     mem_req_data_w;
        wire [BANK_MEM_TAG_WIDTH-1:0]   mem_req_tag_w;
        wire [(((MEM_ATTR_WIDTH) > 0) ? (MEM_ATTR_WIDTH) : 1)-1:0]  mem_req_attr_w;
        assign {
            mem_req_addr_w,
            mem_req_rw_w,
            mem_req_byteen_w,
            mem_req_data_w,
            mem_req_tag_w,
            mem_req_attr_w
        } = mem_req_pdata[i];
        assign mem_bus_tmp_if[i].req_valid       = mem_req_tmp_valid[i];
        assign mem_bus_tmp_if[i].req_data.rw     = mem_req_rw_w;
        assign mem_bus_tmp_if[i].req_data.byteen = mem_req_byteen_w;
        assign mem_bus_tmp_if[i].req_data.data   = mem_req_data_w;
        assign mem_bus_tmp_if[i].req_data.attr   = mem_req_attr_w;
        wire [((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))-1:0] mem_req_line_w = mem_req_addr_w[((32-$clog2(SECTOR_SIZE))-$clog2(NUM_BANKS))-1 -: ((32-$clog2(LINE_SIZE))-$clog2(NUM_BANKS))];
        wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] mem_req_sec_w;
        if ($clog2((LINE_SIZE / SECTOR_SIZE)) != 0) begin : g_sec_w
            assign mem_req_sec_w = mem_req_addr_w[$clog2((LINE_SIZE / SECTOR_SIZE))-1:0];
        end else begin : g_no_sec_w
            assign mem_req_sec_w = '0;
        end
        if (NUM_BANKS > 1) begin : g_multibanks
            if (NUM_BANKS != MEM_PORTS) begin : g_arb_sel
                wire [MEM_ARB_SEL_BITS-1:0] mem_req_arb_sel;
                assign mem_req_arb_sel = mem_req_tmp_idx[i][(((NUM_BANKS) > 1) ? $clog2(NUM_BANKS) : 1)-1 -: MEM_ARB_SEL_BITS];
                assign mem_bus_tmp_if[i].req_data.addr = ((32-$clog2(SECTOR_SIZE))'({mem_req_line_w, mem_req_tmp_idx[i]}) << $clog2((LINE_SIZE / SECTOR_SIZE)))
                                                       | (32-$clog2(SECTOR_SIZE))'(mem_req_sec_w);
                assign mem_bus_tmp_if[i].req_data.tag  = {mem_req_tag_w, mem_req_arb_sel};
            end else begin : g_no_arb_sel
                assign mem_bus_tmp_if[i].req_data.addr = ((32-$clog2(SECTOR_SIZE))'({mem_req_line_w, MEM_PORTS_SEL_WIDTH'(i)}) << $clog2((LINE_SIZE / SECTOR_SIZE)))
                                                       | (32-$clog2(SECTOR_SIZE))'(mem_req_sec_w);
                assign mem_bus_tmp_if[i].req_data.tag  = MEM_TAG_WIDTH'(mem_req_tag_w);
            end
        end else begin : g_singlebank
            assign mem_bus_tmp_if[i].req_data.addr = (32-$clog2(SECTOR_SIZE))'(mem_req_addr_w);
            assign mem_bus_tmp_if[i].req_data.tag  = MEM_TAG_WIDTH'(mem_req_tag_w);
        end
        assign mem_req_tmp_ready[i] = mem_bus_tmp_if[i].req_ready;
    end
    for (genvar i = 0; i < MEM_PORTS; ++i) begin : g_mem_bus_if
        if (WRITE_ENABLE) begin : g_rw
    assign mem_bus_if[i].req_valid  = mem_bus_tmp_if[i].req_valid; 
    assign mem_bus_if[i].req_data   = mem_bus_tmp_if[i].req_data; 
    assign mem_bus_tmp_if[i].req_ready  = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[i].rsp_valid  = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[i].rsp_data   = mem_bus_if[i].rsp_data; 
    assign mem_bus_if[i].rsp_ready  = mem_bus_tmp_if[i].rsp_ready;
        end else begin : g_ro
    assign mem_bus_if[i].req_valid = mem_bus_tmp_if[i].req_valid; 
    assign mem_bus_if[i].req_data.rw = 0; 
    assign mem_bus_if[i].req_data.addr = mem_bus_tmp_if[i].req_data.addr; 
    assign mem_bus_if[i].req_data.data = '0; 
    assign mem_bus_if[i].req_data.byteen = '0; 
    assign mem_bus_if[i].req_data.attr = mem_bus_tmp_if[i].req_data.attr; 
    assign mem_bus_if[i].req_data.tag = mem_bus_tmp_if[i].req_data.tag; 
    assign mem_bus_tmp_if[i].req_ready = mem_bus_if[i].req_ready; 
    assign mem_bus_tmp_if[i].rsp_valid = mem_bus_if[i].rsp_valid; 
    assign mem_bus_tmp_if[i].rsp_data.data = mem_bus_if[i].rsp_data.data; 
    assign mem_bus_tmp_if[i].rsp_data.tag = mem_bus_if[i].rsp_data.tag; 
    assign mem_bus_if[i].rsp_ready = mem_bus_tmp_if[i].rsp_ready;
        end
    end
endmodule
