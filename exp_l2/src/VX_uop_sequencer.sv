module VX_uop_sequencer import
    VX_gpu_pkg::*; #(
    parameter string INSTANCE_ID = "",
    parameter WARP_ID = 0
) (
    input clk,
    input reset,
    VX_ibuffer_if  input_if,
    VX_ibuffer_if output_if
);
    localparam UOP_SEL_W = (((UOP_MAX) > 1) ? $clog2(UOP_MAX) : 1);
    wire [UOP_MAX-1:0]   uop_in_valid;
    ibuffer_t            uop_out_data [UOP_MAX];
    wire [UOP_CTR_W-1:0] uop_out_count [UOP_MAX];
    reg [UOP_CTR_W-1:0] uop_ctr;     
    reg                 uop_active;  
    reg                 uop_done;    
    reg [UOP_SEL_W-1:0] sel_idx_r;
    reg [UOP_CTR_W-1:0] last_ctr_r;
    ibuffer_t           uop_data;
    logic [UOP_SEL_W-1:0] sel_idx_n;
    wire is_uop_input;
    VX_priority_encoder #(
        .N (UOP_MAX),
        .REVERSE (1)
    ) priority_enc (
        .data_in    (uop_in_valid),
        . onehot_out (),
        .index_out  (sel_idx_n),
        .valid_out  (is_uop_input)
    );
    ibuffer_t uop_in_data;
    always_comb begin
        uop_in_data = input_if.data;
        uop_in_data.uuid = get_uop_uuid(input_if.data.uuid, uop_ctr);
    end
    wire uop_start = input_if.valid && is_uop_input && ~uop_active;
    wire uop_next = uop_active && output_if.ready;
    always_ff @(posedge clk) begin
        if (reset) begin
            uop_ctr    <= '0;
            sel_idx_r  <= '0;
            last_ctr_r <= '0;
            uop_active <= 1'b0;
            uop_done   <= 1'b0;
        end else begin
            if (uop_start) begin
                uop_active <= 1'b1;
                uop_ctr    <= UOP_CTR_W'(1);
                sel_idx_r  <= sel_idx_n;
                last_ctr_r <= uop_out_count[sel_idx_n] - UOP_CTR_W'(1);
                uop_data   <= uop_out_data[sel_idx_n];
                uop_done   <= (uop_out_count[sel_idx_n] == UOP_CTR_W'(1));
            end else if (uop_next) begin
                uop_active <= ~uop_done;
                uop_ctr    <= uop_done ? '0 : uop_ctr + UOP_CTR_W'(1);
                uop_data   <= uop_out_data[sel_idx_r];
                uop_done   <= (uop_ctr == last_ctr_r);
            end
        end
    end
    wire [UOP_MAX-1:0] uop_in_start;
    for (genvar i = 0; i < UOP_MAX; ++i) begin : g_start
        assign uop_in_start[i] = uop_start && uop_in_valid[i];
    end
    wire [UOP_MAX-1:0] uop_in_next;
    for (genvar i = 0; i < UOP_MAX; ++i) begin : g_next
        assign uop_in_next[i] = uop_next && uop_in_valid[i];
    end
    assign uop_in_valid[UOP_PACKLD] = (uop_in_data.ex_type == EX_LSU)
                                   && (uop_in_data.op_args.lsu.pack != 0);
    VX_uop_packld uop_packld (
        .clk       (clk),
        .reset     (reset),
        .ibuf_in   (uop_in_data),
        .start     (uop_in_start[UOP_PACKLD]),
        .advance   (uop_in_next[UOP_PACKLD]),
        .uop_idx   (uop_ctr),
        .ibuf_out  (uop_out_data[UOP_PACKLD]),
        .uop_count (uop_out_count[UOP_PACKLD])
    );
    wire uop_hold = is_uop_input && ~uop_active;
    assign output_if.valid = uop_active || (input_if.valid && ~uop_hold);
    always_comb begin
        if (uop_active) begin
            output_if.data     = uop_data;
        end else begin
            output_if.data = input_if.data;
        end
    end
    assign input_if.ready  = output_if.ready && (uop_active ? uop_done : ~uop_hold);
endmodule
