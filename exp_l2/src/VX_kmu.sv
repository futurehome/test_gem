module VX_kmu import VX_gpu_pkg::*; import VX_trace_pkg::*; #(
    parameter string INSTANCE_ID = ""
) (
    input wire clk,
    input wire reset,
    input  wire                         dcr_req_valid,
    input  wire                         dcr_req_rw,
    input  wire [VX_DCR_ADDR_WIDTH-1:0] dcr_req_addr,
    input  wire [VX_DCR_DATA_WIDTH-1:0] dcr_req_data,
    input  wire                         start,
    output wire                         busy,
    VX_kmu_bus_if                kmu_bus_if
);
    reg [32-1:0] dcr_PC;
    reg [32-1:0] dcr_entry;
    reg [2:0][31:0] dcr_grid_dim;
    reg [2:0][CTA_TID_WIDTH:0] dcr_block_dim;
    reg [32-1:0] dcr_param;
    reg [CTA_TID_WIDTH:0] dcr_block_size;
    reg [14:0] dcr_lmem_size;
    reg [2:0][CTA_TID_WIDTH-1:0] dcr_warp_step;
    reg [2:0][NW_WIDTH:0] dcr_cluster_dim;
    reg [31:0] cta_id;
    reg [2:0][31:0] group_origin;
    reg [2:0][NW_WIDTH:0] intra_offset;
    reg running;
    reg [7:0] ctx_id_r;
    reg [2:0][31:0] block_idx_r;
    reg             is_first_r;
    reg [NW_WIDTH:0]                 cluster_size_r;
    reg [14:0]    aligned_lmem_size_r;
    always_ff @(posedge clk) begin
        if (reset) begin
            cluster_size_r      <= (NW_WIDTH+1)'(1);
            aligned_lmem_size_r <= '0;
        end else begin
            cluster_size_r <= (NW_WIDTH+1)'(dcr_cluster_dim[0] * dcr_cluster_dim[1]
                                          * dcr_cluster_dim[2]);
            aligned_lmem_size_r <=
                ((14+1)'(dcr_lmem_size) + (14+1)'(64 - 1))
                & ~((14+1)'(64 - 1));
        end
    end
    wire kmu_bus_if_fire = kmu_bus_if.valid && kmu_bus_if.ready;
    always_ff @(posedge clk) begin
        if (reset) begin
            dcr_cluster_dim <= {3{(NW_WIDTH+1)'(1)}};
        end else if (dcr_req_valid && dcr_req_rw) begin
            case(dcr_req_addr)
                12'h010: dcr_PC[31:0] <= dcr_req_data;
                12'h012: dcr_entry[31:0] <= dcr_req_data;
                12'h014:  dcr_param[31:0] <= dcr_req_data;
                12'h019:  dcr_grid_dim[0] <= dcr_req_data;
                12'h01A:  dcr_grid_dim[1] <= dcr_req_data;
                12'h01B:  dcr_grid_dim[2] <= dcr_req_data;
                12'h016: dcr_block_dim[0] <= dcr_req_data[CTA_TID_WIDTH:0];
                12'h017: dcr_block_dim[1] <= dcr_req_data[CTA_TID_WIDTH:0];
                12'h018: dcr_block_dim[2] <= dcr_req_data[CTA_TID_WIDTH:0];
                12'h01C:   dcr_lmem_size  <= dcr_req_data[14:0];
                12'h01D:  dcr_block_size <= dcr_req_data[CTA_TID_WIDTH:0];
                12'h01E: dcr_warp_step[0] <= dcr_req_data[CTA_TID_WIDTH-1:0];
                12'h01F: dcr_warp_step[1] <= dcr_req_data[CTA_TID_WIDTH-1:0];
                12'h020: dcr_warp_step[2] <= dcr_req_data[CTA_TID_WIDTH-1:0];
                12'h021: dcr_cluster_dim[0] <= dcr_req_data[NW_WIDTH:0];
                12'h022: dcr_cluster_dim[1] <= dcr_req_data[NW_WIDTH:0];
                12'h023: dcr_cluster_dim[2] <= dcr_req_data[NW_WIDTH:0];
                default: ;
            endcase
        end
    end
    wire [NW_WIDTH:0] intra_x_n = intra_offset[0] + 1'b1;
    wire [NW_WIDTH:0] intra_y_n = intra_offset[1] + 1'b1;
    wire [NW_WIDTH:0] intra_z_n = intra_offset[2] + 1'b1;
    wire intra_x_wrap = (intra_x_n == dcr_cluster_dim[0]);
    wire intra_y_wrap = intra_x_wrap && (intra_y_n == dcr_cluster_dim[1]);
    wire intra_z_wrap = intra_y_wrap && (intra_z_n == dcr_cluster_dim[2]);
    wire group_complete = intra_z_wrap;
    wire [31:0] origin_x_n = group_origin[0] + 32'(dcr_cluster_dim[0]);
    wire [31:0] origin_y_n = group_origin[1] + 32'(dcr_cluster_dim[1]);
    wire [31:0] origin_z_n = group_origin[2] + 32'(dcr_cluster_dim[2]);
    wire grid_nonempty = (dcr_grid_dim[0] != 0)
                      && (dcr_grid_dim[1] != 0)
                      && (dcr_grid_dim[2] != 0);
    reg raster_start_r;
    always @(posedge clk) begin
        if (reset) begin
            raster_start_r <= 1'b0;
        end else if (start) begin
            raster_start_r <= ~grid_nonempty;
        end else begin
            raster_start_r <= 1'b0;
        end
    end
    wire [NW_WIDTH:0] intra_nx = intra_x_wrap ? '0 : intra_x_n;
    wire [NW_WIDTH:0] intra_ny = intra_x_wrap ? (intra_y_wrap ? '0 : intra_y_n)
                                              : intra_offset[1];
    wire [NW_WIDTH:0] intra_nz = intra_y_wrap ? (intra_z_wrap ? '0 : intra_z_n)
                                              : intra_offset[2];
    wire next_is_last = ((intra_nx + 1'b1) == dcr_cluster_dim[0])
                     && ((intra_ny + 1'b1) == dcr_cluster_dim[1])
                     && ((intra_nz + 1'b1) == dcr_cluster_dim[2]);
    wire first_is_last = ((NW_WIDTH+1)'(1) == dcr_cluster_dim[0])
                      && ((NW_WIDTH+1)'(1) == dcr_cluster_dim[1])
                      && ((NW_WIDTH+1)'(1) == dcr_cluster_dim[2]);
    reg is_last_r;
    always_ff @(posedge clk) begin
        if (reset) begin
            is_last_r <= 1'b1;
        end else if (start) begin
            is_last_r <= first_is_last;
        end else if (kmu_bus_if_fire) begin
            is_last_r <= next_is_last;
        end
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            running   <= 0;
            ctx_id_r  <= '0;
            block_idx_r <= '0;
            is_first_r  <= 1'b0;
        end else if (start) begin
            running   <= grid_nonempty;
            cta_id    <= 0;
            group_origin <= '0;
            intra_offset <= '0;
            ctx_id_r  <= ctx_id_r + 8'(1);
            block_idx_r <= '0;         
            is_first_r  <= 1'b1;       
        end else if (kmu_bus_if_fire) begin
            cta_id <= cta_id + 1;
            if (intra_x_wrap) begin
                intra_offset[0] <= 0;
            end else begin
                intra_offset[0] <= intra_x_n;
            end
            if (intra_x_wrap) begin
                if (intra_y_wrap) begin
                    intra_offset[1] <= 0;
                end else begin
                    intra_offset[1] <= intra_y_n;
                end
            end
            if (intra_y_wrap) begin
                if (intra_z_wrap) begin
                    intra_offset[2] <= 0;
                end else begin
                    intra_offset[2] <= intra_z_n;
                end
            end
            if (group_complete) begin
                if (origin_x_n == dcr_grid_dim[0]) begin
                    group_origin[0] <= 0;
                    if (origin_y_n == dcr_grid_dim[1]) begin
                        group_origin[1] <= 0;
                        if (origin_z_n == dcr_grid_dim[2]) begin
                            group_origin[2] <= 0;
                            running <= 0;  
                        end else begin
                            group_origin[2] <= origin_z_n;
                        end
                    end else begin
                        group_origin[1] <= origin_y_n;
                    end
                end else begin
                    group_origin[0] <= origin_x_n;
                end
            end
            is_first_r <= group_complete;
            if (group_complete) begin
                if (origin_x_n == dcr_grid_dim[0]) begin
                    block_idx_r[0] <= '0;
                    if (origin_y_n == dcr_grid_dim[1]) begin
                        block_idx_r[1] <= '0;
                        block_idx_r[2] <= (origin_z_n == dcr_grid_dim[2]) ? 32'd0 : origin_z_n;
                    end else begin
                        block_idx_r[1] <= origin_y_n;
                        block_idx_r[2] <= group_origin[2];
                    end
                end else begin
                    block_idx_r[0] <= origin_x_n;
                    block_idx_r[1] <= group_origin[1];
                    block_idx_r[2] <= group_origin[2];
                end
            end else begin
                block_idx_r[0] <= intra_x_wrap ? group_origin[0] : (group_origin[0] + 32'(intra_x_n));
                if (intra_x_wrap) begin
                    block_idx_r[1] <= intra_y_wrap ? group_origin[1] : (group_origin[1] + 32'(intra_y_n));
                end
                if (intra_y_wrap) begin
                    block_idx_r[2] <= group_origin[2] + 32'(intra_z_n);
                end
            end
        end
    end
    kmu_compute_args_t kmu_comp;
    assign kmu_comp.__padding  = '0;
    assign kmu_comp.grid_dim   = dcr_grid_dim;
    assign kmu_comp.block_idx  = block_idx_r;
    assign kmu_comp.block_dim  = dcr_block_dim;
    assign kmu_comp.block_size = dcr_block_size;
    assign kmu_comp.warp_step  = dcr_warp_step;
    assign kmu_comp.cluster_size = cluster_size_r;
    assign kmu_comp.is_first_of_cluster = is_first_r;
    kmu_req_t kmu_req;
    assign kmu_req.kind      = KMU_KIND_COMPUTE;
    assign kmu_req.PC        = from_fullPC(dcr_PC);
    assign kmu_req.entry     = from_fullPC(dcr_entry);
    assign kmu_req.param     = 32'(dcr_param);
    assign kmu_req.ctx_id    = ctx_id_r;
    assign kmu_req.aligned_lmem_size = aligned_lmem_size_r;
    assign kmu_req.args.compute = kmu_comp;
    assign kmu_bus_if.valid = running;
    assign kmu_bus_if.data  = KMU_DATAW'(kmu_req);
    assign kmu_bus_if.kind  = kmu_req.kind;
    assign kmu_bus_if.eop   = is_last_r;
    assign kmu_bus_if.dest  = '0;
    assign busy = running | raster_start_r;
endmodule
