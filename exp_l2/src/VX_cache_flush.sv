module VX_cache_flush import VX_gpu_pkg::*; #(
    parameter BANK_ID    = 0,
    parameter CACHE_SIZE = 1024,               
    parameter LINE_SIZE  = 64,                 
    parameter NUM_BANKS  = 1,                  
    parameter NUM_WAYS   = 1,                  
    parameter WRITEBACK  = 0                   
) (
    input  wire clk,
    input  wire reset,
    input  wire flush_begin,
    output wire flush_end,
    output wire flush_init,
    output wire flush_valid,
    output wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] flush_line,
    output wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] flush_way,
    input  wire flush_ready,
    input  wire mshr_empty,
    input  wire bank_empty
);
    localparam CTR_WIDTH = $clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))) + (WRITEBACK ? $clog2(NUM_WAYS) : 0);
    localparam STATE_IDLE  = 0;
    localparam STATE_INIT  = 1;
    localparam STATE_WAIT1 = 2;
    localparam STATE_FLUSH = 3;
    localparam STATE_WAIT2 = 4;
    localparam STATE_DONE  = 5;
    reg [2:0] state, state_n;
    reg [CTR_WIDTH-1:0] counter;
    reg flush_pending_r, flush_pending_n;
    always @(*) begin
        state_n = state;
        flush_pending_n = flush_pending_r;
        case (state)
            default : begin
                if (flush_begin) begin
                    state_n = STATE_WAIT1;
                end
            end
            STATE_INIT: begin
                if (flush_begin) begin
                    flush_pending_n = 1'b1;
                end
                if (counter == ((2 ** $clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))))-1)) begin
                    state_n = flush_pending_n ? STATE_DONE : STATE_IDLE;
                    flush_pending_n = 1'b0;
                end
            end
            STATE_WAIT1: begin
                if (mshr_empty && bank_empty) begin
                    state_n = STATE_FLUSH;
                end
            end
            STATE_FLUSH: begin
                if (counter == ((2 ** CTR_WIDTH)-1) && flush_ready) begin
                    state_n = (BANK_ID == 0) ? STATE_DONE : STATE_WAIT2;
                end
            end
            STATE_WAIT2: begin
                if (bank_empty) begin
                    state_n = STATE_DONE;
                end
            end
            STATE_DONE: begin
                state_n = STATE_IDLE;
            end
        endcase
    end
    always @(posedge clk) begin
        if (reset) begin
            state          <= STATE_INIT;
            counter        <= '0;
            flush_pending_r <= 1'b0;
        end else begin
            state          <= state_n;
            flush_pending_r <= flush_pending_n;
            if (state != STATE_IDLE) begin
                if ((state == STATE_INIT)
                || ((state == STATE_FLUSH) && flush_ready)) begin
                    counter <= counter + CTR_WIDTH'(1);
                end
            end else begin
                counter <= '0;
            end
        end
    end
    assign flush_end   = (state == STATE_DONE);
    assign flush_init  = (state == STATE_INIT);
    assign flush_valid = (state == STATE_FLUSH);
    assign flush_line  = counter[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0];
    if (WRITEBACK && (NUM_WAYS > 1)) begin : g_flush_way
        assign flush_way = counter[$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))) +: $clog2(NUM_WAYS)];
    end else begin : g_flush_way_all
        assign flush_way = '0;
    end
endmodule
