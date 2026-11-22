module plru_decoder import VX_gpu_pkg::*; #(
    parameter NUM_WAYS      = 1,
    parameter WAY_IDX_BITS  = $clog2(NUM_WAYS),
    parameter WAY_IDX_WIDTH = (((WAY_IDX_BITS) > 0) ? (WAY_IDX_BITS) : 1)
) (
    input wire [WAY_IDX_WIDTH-1:0]    way_idx,
    output wire [(((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1)-1:0] lru_data,
    output wire [(((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1)-1:0] lru_mask
);
    if (NUM_WAYS > 1) begin : g_dec
        wire [(((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1)-1:0] data;
        wire [(((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1)-1:0] mask;
        for (genvar i = 0; i < NUM_WAYS-1; ++i) begin : g_i
            if (i == 0) begin : g_i_0
                assign mask[i] = 1'b1;
            end else if (i % 2 == 1) begin : g_i_odd
                assign mask[i] = mask[(i-1)/2] & ~way_idx[WAY_IDX_BITS-$clog2(i+2)+1];
            end else begin : g_i_even
                assign mask[i] = mask[(i-2)/2] & way_idx[WAY_IDX_BITS-$clog2(i+2)+1];
            end
            assign data[i] = ~way_idx[WAY_IDX_BITS-$clog2(i+2)];
        end
        assign lru_data = data;
        assign lru_mask = mask;
    end else begin : g_no_dec
        assign lru_data = '0;
        assign lru_mask = '0;
    end
endmodule
module plru_encoder #(
    parameter NUM_WAYS      = 1,
    parameter WAY_IDX_BITS  = $clog2(NUM_WAYS),
    parameter WAY_IDX_WIDTH = (((WAY_IDX_BITS) > 0) ? (WAY_IDX_BITS) : 1)
) (
    input wire [(((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1)-1:0] lru_in,
    output wire [WAY_IDX_WIDTH-1:0] way_idx
);
    if (NUM_WAYS > 1) begin : g_enc
        wire [WAY_IDX_BITS-1:0] tmp;
        for (genvar i = 0; i < WAY_IDX_BITS; ++i) begin : g_i
            if (i == 0) begin : g_i_0
                assign tmp[WAY_IDX_WIDTH-1] = lru_in[0];
            end else begin : g_i_n
                VX_mux #(
                    .N (2**i)
                ) mux (
                    .data_in  (lru_in[((2**i)-1)+:(2**i)]),
                    .sel_in   (tmp[WAY_IDX_BITS-1-:i]),
                    .data_out (tmp[WAY_IDX_BITS-1-i])
                );
            end
        end
        assign way_idx = tmp;
    end else begin : g_no_enc
        assign way_idx = '0;
    end
endmodule
module VX_cache_repl #(
    parameter CACHE_SIZE = 1024,
    parameter LINE_SIZE  = 64,                 
    parameter NUM_BANKS  = 1,                  
    parameter NUM_WAYS   = 1,                  
    parameter REPL_POLICY = 1      
) (
    input wire clk,
    input wire reset,
    input wire stall,
    input wire init,
    input wire lookup_valid,
    input wire lookup_hit,
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] lookup_line,
    input wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] lookup_way,
    input wire repl_valid,
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] repl_line,
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] repl_line_n,  
    output wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] repl_way
);
    localparam WAY_SEL_WIDTH = ((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1);
    if (NUM_WAYS > 1) begin : g_enable
        if (REPL_POLICY == 2) begin : g_plru
            localparam LRU_WIDTH = (((NUM_WAYS-1) > 0) ? (NUM_WAYS-1) : 1);
            wire [LRU_WIDTH-1:0] plru_rdata;
            wire [LRU_WIDTH-1:0] plru_wdata;
            wire [LRU_WIDTH-1:0] plru_wmask;
            VX_dp_ram #(
                .DATAW (LRU_WIDTH),
                .SIZE  (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
                .WRENW (LRU_WIDTH),
                .OUT_REG (1),
                .RDW_MODE ("R")
            ) plru_store (
                .clk   (clk),
                .reset (1'b0),
                .read  (~stall),
                .write (init || (lookup_valid && lookup_hit)),
                .wren  (init ? '1 : plru_wmask),
                .waddr (lookup_line),
                .raddr (repl_line_n),
                .wdata (init ? '0 : plru_wdata),
                .rdata (plru_rdata)
            );
            plru_decoder #(
                .NUM_WAYS (NUM_WAYS)
            ) plru_dec (
                .way_idx  (lookup_way),
                .lru_data (plru_wdata),
                .lru_mask (plru_wmask)
            );
            plru_encoder #(
                .NUM_WAYS (NUM_WAYS)
            ) plru_enc (
                .lru_in  (plru_rdata),
                .way_idx (repl_way)
            );
        end else if (REPL_POLICY == 1) begin : g_fifo
            wire [WAY_SEL_WIDTH-1:0] fifo_rdata;
            wire [WAY_SEL_WIDTH-1:0] fifo_wdata = fifo_rdata + 1;
            VX_dp_ram #(
                .DATAW (WAY_SEL_WIDTH),
                .SIZE  (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
                .OUT_REG (1),
                .RDW_MODE ("R")
            ) fifo_store (
                .clk   (clk),
                .reset (1'b0),
                .read  (~stall),
                .write (init || repl_valid),
                .wren  (1'b1),
                .waddr (repl_line),
                .raddr (repl_line_n),
                .wdata (init ? '0 : fifo_wdata),
                .rdata (fifo_rdata)
            );
            assign repl_way = fifo_rdata;
        end else begin : g_random
            localparam STATE_W = 2 * WAY_SEL_WIDTH;
            reg [STATE_W-1:0] rng_state;
            wire rng_fb = ~(rng_state[STATE_W-1] ^ rng_state[STATE_W-2]);
            always @(posedge clk) begin
                if (reset) begin
                    rng_state <= {STATE_W{1'b1}};
                end else if (repl_valid) begin
                    rng_state <= {rng_state[STATE_W-2:0], rng_fb};
                end
            end
            assign repl_way = rng_state[WAY_SEL_WIDTH-1:0]
                            ^ rng_state[STATE_W-1 -: WAY_SEL_WIDTH]
                            ^ repl_line[WAY_SEL_WIDTH-1:0];
        end
    end else begin : g_disable
        assign repl_way = 1'b0;
    end
endmodule
