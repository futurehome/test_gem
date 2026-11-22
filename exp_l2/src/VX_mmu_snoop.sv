module VX_mmu_snoop import VX_gpu_pkg::*; (
    input wire              clk,
    input wire              reset,
    VX_dcr_bus_if     dcr_bus_in_if,    
    VX_dcr_bus_if    dcr_bus_out_if,   
    output wire             vm_active,
    VX_tlb_flush_if  dmmu_flush_if,
    VX_tlb_flush_if  immu_flush_if
);
    wire dcr_wr     = dcr_bus_in_if.req_valid && dcr_bus_in_if.req_data.rw;
    wire is_satp_lo = dcr_wr && (dcr_bus_in_if.req_data.addr == 12'h004);
    wire is_satp_hi = dcr_wr && (dcr_bus_in_if.req_data.addr == 12'h005);
    reg vm_active_r;
    always @(posedge clk) begin
        if (reset) begin
            vm_active_r <= 1'b0;
        end else if (is_satp_lo) begin
            vm_active_r <= dcr_bus_in_if.req_data.data[31];
        end
    end
    assign vm_active = vm_active_r;
    wire flush_done = dmmu_flush_if.done && immu_flush_if.done;
    reg  tlb_flush_r;
    always @(posedge clk) begin
        if (reset) begin
            tlb_flush_r <= 1'b0;
        end else if (is_satp_hi) begin
            tlb_flush_r <= 1'b1;
        end else if (flush_done) begin
            tlb_flush_r <= 1'b0;
        end
    end
    assign dmmu_flush_if.req = tlb_flush_r;
    assign immu_flush_if.req = tlb_flush_r;
    assign dcr_bus_out_if.req_valid = dcr_bus_in_if.req_valid;
    assign dcr_bus_out_if.req_data  = dcr_bus_in_if.req_data;
    assign dcr_bus_in_if.rsp_valid  = dcr_bus_out_if.rsp_valid;
    assign dcr_bus_in_if.rsp_data   = dcr_bus_out_if.rsp_data;
endmodule
