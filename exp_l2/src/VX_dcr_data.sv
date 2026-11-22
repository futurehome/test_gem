module VX_dcr_data import VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter CORE_ID = 0
) (
    input wire              clk,
    input wire              reset,
    VX_dcr_bus_if     dcr_bus_if,
    VX_dcr_csr_if    dcr_csr_if,
    VX_dcr_flush_if  dcr_flush_if
);
    wire [7:0]  mpm_class      = dcr_bus_if.req_data.data[22 +: 8];
    wire [5:0]  mpm_tag_idx    = dcr_bus_if.req_data.data[16 +: 6];
    wire [15:0] mpm_target_cid = dcr_bus_if.req_data.data[0  +:16];
    wire [12-1:0] mpm_csr_addr = mpm_tag_idx[5]
        ? (12'(12'hB80) + 12'(mpm_tag_idx[4:0]))
        : (12'(12'hB00)   + 12'(mpm_tag_idx[4:0]));
    reg                         dcr_csr_pending_r;
    reg [12-1:0] dcr_csr_addr_r;
    reg [7:0]                   dcr_csr_class_r;
    wire is_mpm_read = dcr_bus_if.req_valid
                    && ~dcr_bus_if.req_data.rw
                    && (dcr_bus_if.req_data.addr == 12'h001)
                    && (mpm_target_cid == 16'(CORE_ID))
                    && ~dcr_csr_pending_r;
    always @(posedge clk) begin
        if (reset) begin
            dcr_csr_pending_r <= 1'b0;
            dcr_csr_addr_r    <= '0;
            dcr_csr_class_r   <= '0;
        end else if (is_mpm_read) begin
            dcr_csr_pending_r <= 1'b1;
            dcr_csr_addr_r    <= mpm_csr_addr;
            dcr_csr_class_r   <= mpm_class;
        end else if (dcr_csr_if.ready) begin
            dcr_csr_pending_r <= 1'b0;
        end
    end
    assign dcr_csr_if.valid = dcr_csr_pending_r;
    assign dcr_csr_if.addr  = dcr_csr_addr_r;
    assign dcr_csr_if.mpm_class = dcr_csr_class_r;
    wire dcr_csr_if_fire = dcr_csr_if.valid && dcr_csr_if.ready;
    reg flush_pending_r;
    wire is_flush_read = dcr_bus_if.req_valid
                      && ~dcr_bus_if.req_data.rw
                      && (dcr_bus_if.req_data.addr == 12'h000)
                      && (mpm_target_cid == 16'(CORE_ID))
                      && ~flush_pending_r;
    always @(posedge clk) begin
        if (reset) begin
            flush_pending_r <= 1'b0;
        end else if (is_flush_read) begin
            flush_pending_r <= 1'b1;
        end else if (dcr_flush_if.done) begin
            flush_pending_r <= 1'b0;
        end
    end
    assign dcr_flush_if.req = flush_pending_r;
    wire flush_done = flush_pending_r && dcr_flush_if.done;
    reg         rsp_valid_r;
    dcr_rsp_t   rsp_data_r;
    always @(posedge clk) begin
        if (reset) begin
            rsp_valid_r <= 1'b0;
            rsp_data_r  <= '0;
        end else begin
            rsp_valid_r <= dcr_csr_if_fire || flush_done;
            if (dcr_csr_if_fire) begin
                rsp_data_r <= dcr_csr_if.value;
            end else if (flush_done) begin
                rsp_data_r <= '0;
            end
        end
    end
    assign dcr_bus_if.rsp_valid = rsp_valid_r;
    assign dcr_bus_if.rsp_data  = rsp_data_r;
endmodule
