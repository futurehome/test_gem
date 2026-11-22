module VX_ticket_lock #(
    parameter N    = 2,
    parameter LOGN = (((N) > 1) ? $clog2(N) : 1)
) (
    input  wire            clk,
    input wire             reset,
    input wire             aquire_en,
    input wire             release_en,
    output wire [LOGN-1:0] acquire_id,
    output wire [LOGN-1:0] release_id,
    output wire            full,
    output wire            empty
);
    reg [LOGN-1:0] rd_ctr_r, wr_ctr_r;
    always @(posedge clk) begin
        if (reset) begin
            rd_ctr_r <= '0;
            wr_ctr_r <= '0;
        end else begin
            if (aquire_en && !full) begin
                wr_ctr_r <= wr_ctr_r + 1;
            end
            if (release_en && !empty) begin
                rd_ctr_r <= rd_ctr_r + 1;
            end
        end
    end
    VX_pending_size #(
        .SIZE  (N),
        .INCRW (1),
        .DECRW (1)
    ) pending_size (
        .clk       (clk),
        .reset     (reset),
        .incr      (aquire_en),
        .decr      (release_en),
        .empty     (empty),
        .full      (full),
        . alm_empty (),
        . alm_full (),
        . size ()
    );
    assign acquire_id = wr_ctr_r;
    assign release_id = rd_ctr_r;
endmodule
