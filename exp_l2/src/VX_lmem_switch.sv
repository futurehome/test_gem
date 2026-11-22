module VX_lmem_switch import VX_gpu_pkg::*; #(
    parameter GLOBAL_OUT_BUF = 0,
    parameter LOCAL_OUT_BUF = 0,
    parameter RSP_OUT_BUF = 0,
    parameter string ARBITER = "R"
) (
    input wire              clk,
    input wire              reset,
    VX_lsu_mem_if     lsu_in_if,
    VX_lsu_mem_if    global_out_if,
    VX_lsu_mem_if    local_out_if
);
    localparam REQ_DATAW = 4 + 1 + 4 * (LSU_WORD_SIZE + LSU_ADDR_WIDTH + MEM_ATTR_WIDTH + LSU_WORD_SIZE * 8) + LSU_TAG_WIDTH;
    localparam RSP_DATAW = 4 + 4 * (LSU_WORD_SIZE * 8) + LSU_TAG_WIDTH;
    wire [4-1:0] is_addr_local_mask;
    for (genvar i = 0; i < 4; ++i) begin : g_is_addr_local_mask
        assign is_addr_local_mask[i] = lsu_in_if.req_data.user[i][MEM_ATTR_LOCAL_OFFS];
    end
    wire [4-1:0] global_mask = lsu_in_if.req_data.mask & ~is_addr_local_mask;
    wire [4-1:0] local_mask  = lsu_in_if.req_data.mask &  is_addr_local_mask;
    wire is_addr_global = |global_mask;
    wire is_addr_local  = |local_mask;
    wire req_global_ready;
    wire req_local_ready;
    assign lsu_in_if.req_ready = (!is_addr_global || req_global_ready)
                              && (!is_addr_local  || req_local_ready);
    VX_elastic_buffer #(
        .DATAW   (REQ_DATAW),
        .SIZE    ((((GLOBAL_OUT_BUF & 7) < (2)) ? (GLOBAL_OUT_BUF & 7) : (2))),
        .OUT_REG ((((GLOBAL_OUT_BUF & 7) < 2) ? (GLOBAL_OUT_BUF & 7) : ((GLOBAL_OUT_BUF & 7) - 2)))
    ) req_global_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (lsu_in_if.req_valid && is_addr_global),
        .data_in   ({
            global_mask,
            lsu_in_if.req_data.rw,
            lsu_in_if.req_data.addr,
            lsu_in_if.req_data.data,
            lsu_in_if.req_data.byteen,
            lsu_in_if.req_data.user,
            lsu_in_if.req_data.tag
        }),
        .ready_in  (req_global_ready),
        .valid_out (global_out_if.req_valid),
        .data_out  (global_out_if.req_data),
        .ready_out (global_out_if.req_ready)
    );
    wire [4-1:0][MEM_ATTR_WIDTH-1:0] local_user;
    for (genvar i = 0; i < 4; ++i) begin : g_local_user
        assign local_user[i] = lsu_in_if.req_data.user[i];
    end
    VX_elastic_buffer #(
        .DATAW   (REQ_DATAW),
        .SIZE    ((((LOCAL_OUT_BUF & 7) < (2)) ? (LOCAL_OUT_BUF & 7) : (2))),
        .OUT_REG ((((LOCAL_OUT_BUF & 7) < 2) ? (LOCAL_OUT_BUF & 7) : ((LOCAL_OUT_BUF & 7) - 2)))
    ) req_local_buf (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (lsu_in_if.req_valid && is_addr_local),
        .data_in   ({
            local_mask,
            lsu_in_if.req_data.rw,
            lsu_in_if.req_data.addr,
            lsu_in_if.req_data.data,
            lsu_in_if.req_data.byteen,
            local_user,
            lsu_in_if.req_data.tag
        }),
        .ready_in  (req_local_ready),
        .valid_out (local_out_if.req_valid),
        .data_out  (local_out_if.req_data),
        .ready_out (local_out_if.req_ready)
    );
    VX_stream_arb #(
        .NUM_INPUTS (2),
        .DATAW      (RSP_DATAW),
        .ARBITER    (ARBITER),
        .OUT_BUF    (RSP_OUT_BUF)
    ) rsp_arb (
        .clk       (clk),
        .reset     (reset),
        .valid_in  ({
            local_out_if.rsp_valid,
            global_out_if.rsp_valid
        }),
        .ready_in  ({
            local_out_if.rsp_ready,
            global_out_if.rsp_ready
        }),
        .data_in   ({
            local_out_if.rsp_data,
            global_out_if.rsp_data
        }),
        .data_out  (lsu_in_if.rsp_data),
        .valid_out (lsu_in_if.rsp_valid),
        .ready_out (lsu_in_if.rsp_ready),
        . sel_out ()
    );
endmodule
