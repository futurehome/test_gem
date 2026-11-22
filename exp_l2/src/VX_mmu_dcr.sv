module VX_mmu_dcr import VX_gpu_pkg::*; #(
    parameter NUM_CLUSTERS = 1
) (
    input wire clk,
    input wire reset,
    VX_dcr_bus_if  dcr_bus_if,       
    VX_dcr_bus_if dcr_bus_out_if,   
    output wire [32-1:0] satp,
    output wire                    flush_req,
    input  wire [NUM_CLUSTERS-1:0] cluster_flush_done,
    input  wire                    walker_flush_done,
    input  wire                    fault_valid,
    input  wire [32-1:0] fault_va,
    input  wire [1:0]              fault_access,
    input  wire                    fault_amo
);
    wire        dcr_wr    = dcr_bus_if.req_valid && dcr_bus_if.req_data.rw;
    wire        dcr_rd    = dcr_bus_if.req_valid && ~dcr_bus_if.req_data.rw;
    wire [31:0] dcr_wdata = dcr_bus_if.req_data.data[31:0];
    wire is_satp_lo    = dcr_wr && (dcr_bus_if.req_data.addr == 12'h004);
    wire is_satp_hi    = dcr_wr && (dcr_bus_if.req_data.addr == 12'h005);
    wire is_fault_clr  = dcr_wr && (dcr_bus_if.req_data.addr == 12'h008);
    reg [32-1:0] satp_r;
    always @(posedge clk) begin
        if (reset) begin
            satp_r <= '0;
        end else begin
            if (is_satp_lo) begin
                satp_r[31:0] <= dcr_wdata;
            end
        end
    end
    assign satp = satp_r;
    reg flush_pending_r;
    wire flush_done_all = (& cluster_flush_done) && walker_flush_done;
    always @(posedge clk) begin
        if (reset) begin
            flush_pending_r <= 1'b0;
        end else if (is_satp_hi) begin
            flush_pending_r <= 1'b1;
        end else if (flush_pending_r && flush_done_all) begin
            flush_pending_r <= 1'b0;
        end
    end
    assign flush_req = flush_pending_r;
    reg                    fault_valid_r;
    reg [32-1:0] fault_va_r;
    reg [1:0]              fault_acc_r;
    reg                    fault_amo_r;
    always @(posedge clk) begin
        if (reset || is_satp_hi) begin
            fault_valid_r <= 1'b0;
        end else if (is_fault_clr) begin
            fault_valid_r <= 1'b0;
        end else if (fault_valid && ~fault_valid_r) begin
            fault_valid_r <= 1'b1;
            fault_va_r    <= fault_va;
            fault_acc_r   <= fault_access;
            fault_amo_r   <= fault_amo;
        end
    end
    wire [31:0] fault_info_word = fault_valid_r
        ? (32'(4'h1)
          | ((32'(fault_acc_r) << 4'h1) & 32'(4'h6))
          | (fault_amo_r ? 32'(4'h8) : 32'd0))
        : 32'd0;
    wire is_fault_info_rd = dcr_rd && (dcr_bus_if.req_data.addr == 12'h008);
    wire is_fault_va_rd   = dcr_rd && (dcr_bus_if.req_data.addr == 12'h006);
    wire is_fault_vahi_rd = dcr_rd && (dcr_bus_if.req_data.addr == 12'h007);
    wire is_mmu_rd = is_fault_info_rd || is_fault_va_rd || is_fault_vahi_rd;
    reg       mmu_rsp_valid_r;
    reg [31:0] mmu_rsp_data_r;
    always @(posedge clk) begin
        if (reset) begin
            mmu_rsp_valid_r <= 1'b0;
        end else if (is_mmu_rd) begin
            mmu_rsp_valid_r <= 1'b1;
        end else if (dcr_bus_if.req_valid) begin
            mmu_rsp_valid_r <= 1'b0;
        end
        if (is_fault_info_rd) begin
            mmu_rsp_data_r <= fault_info_word;
        end else if (is_fault_va_rd) begin
            mmu_rsp_data_r <= fault_va_r[31:0];
        end else if (is_fault_vahi_rd) begin
            mmu_rsp_data_r <= 32'd0;
        end
    end
    assign dcr_bus_out_if.req_valid = dcr_bus_if.req_valid;
    assign dcr_bus_out_if.req_data  = dcr_bus_if.req_data;
    assign dcr_bus_if.rsp_valid = mmu_rsp_valid_r || dcr_bus_out_if.rsp_valid;
    assign dcr_bus_if.rsp_data  = mmu_rsp_valid_r ? dcr_rsp_t'(mmu_rsp_data_r)
                                                  : dcr_bus_out_if.rsp_data;
endmodule
