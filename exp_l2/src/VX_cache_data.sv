module VX_cache_data import VX_gpu_pkg::*; #(
    parameter CACHE_SIZE        = 1024,        
    parameter LINE_SIZE         = 16,          
    parameter NUM_BANKS         = 1,           
    parameter NUM_WAYS          = 1,           
    parameter WORD_SIZE         = 1,           
    parameter SECTOR_SIZE       = LINE_SIZE,   
    parameter WRITE_ENABLE      = 1,           
    parameter WRITEBACK         = 0,           
    parameter DIRTY_BYTES       = 0            
) (
    input wire                          clk,
    input wire                          reset,
    input wire                          init,
    input wire                          fill,
    input wire                          flush,
    input wire                          read,
    input wire                          write,
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]  line_idx,
    input wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0]  evict_way,
    input wire [NUM_WAYS-1:0]           tag_matches,
    input wire [(LINE_SIZE / WORD_SIZE)-1:0][(8 * WORD_SIZE)-1:0] fill_data,
    input wire [(8 * WORD_SIZE)-1:0]     write_word,
    input wire [WORD_SIZE-1:0]          write_byteen,
    input wire [((($clog2((LINE_SIZE / WORD_SIZE))) > 0) ? ($clog2((LINE_SIZE / WORD_SIZE))) : 1)-1:0] word_idx,
    input wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_idx,  
    input wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0]  way_idx_r,
    output wire [(8 * LINE_SIZE)-1:0]    read_data,
    output wire [LINE_SIZE-1:0]         evict_byteen
);
    localparam WAY_SEL_BITS    = $clog2(NUM_WAYS);
    localparam DATA_RAM_DEPTH  = ((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)) * NUM_WAYS;
    localparam DATA_ADDR_WIDTH = (((DATA_RAM_DEPTH) > 1) ? $clog2(DATA_RAM_DEPTH) : 1);
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] hit_way;
    VX_onehot_encoder #(
        .N (NUM_WAYS)
    ) hit_way_enc (
        .data_in  (tag_matches),
        .data_out (hit_way),
        . valid_out ()
    );
    wire is_evict = fill || flush;
    wire hit_any  = (| tag_matches);
    wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0] way_sel = is_evict ? evict_way : hit_way;
    wire [DATA_ADDR_WIDTH-1:0] data_addr;
    if (NUM_WAYS > 1) begin : g_way_addr
        assign data_addr = DATA_ADDR_WIDTH'({way_sel[WAY_SEL_BITS-1:0], line_idx});
    end else begin : g_no_way_addr
        assign data_addr = line_idx;
    end
    if (DIRTY_BYTES != 0) begin : g_dirty_bytes
        wire [(LINE_SIZE / WORD_SIZE)-1:0][WORD_SIZE-1:0] write_mask;
        for (genvar i = 0; i < (LINE_SIZE / WORD_SIZE); ++i) begin : g_write_mask
            wire word_en = ((LINE_SIZE / WORD_SIZE) == 1) || (word_idx == i);
            assign write_mask[i] = write_byteen & {WORD_SIZE{word_en}};
        end
        wire [NUM_WAYS-1:0][LINE_SIZE-1:0] byteen_rdata;
        for (genvar i = 0; i < NUM_WAYS; ++i) begin : g_byteen_store
            wire [LINE_SIZE-1:0] byteen_wdata = {LINE_SIZE{write}};  
            wire [LINE_SIZE-1:0] byteen_wren  = {LINE_SIZE{init || fill || flush}} | write_mask;
            wire byteen_write = ((fill || flush) && ((NUM_WAYS == 1) || (evict_way == i)))
                             || (write && tag_matches[i])
                             || init;
            wire byteen_read  = fill || flush;
            VX_sp_ram #(
                .DATAW   (LINE_SIZE),
                .WRENW   (LINE_SIZE),
                .SIZE    (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
                .OUT_REG (1),
                .LUTRAM  (1),
                .RDW_MODE ("R")
            ) byteen_store (
                .clk   (clk),
                .reset (reset),
                .read  (byteen_read),
                .write (byteen_write),
                .wren  (byteen_wren),
                .addr  (line_idx),
                .wdata (byteen_wdata),
                .rdata (byteen_rdata[i])
            );
        end
        assign evict_byteen = byteen_rdata[way_idx_r];
    end else begin : g_no_dirty_bytes
        assign evict_byteen = '1;  
    end
    wire [(LINE_SIZE / WORD_SIZE)-1:0][(8 * WORD_SIZE)-1:0] line_rdata;
    for (genvar s = 0; s < (LINE_SIZE / WORD_SIZE); ++s) begin : g_data_slice
        localparam WRENW = WRITE_ENABLE ? WORD_SIZE : 1;
        localparam SLICE_SECTOR = s / (SECTOR_SIZE / WORD_SIZE);
        wire word_en = ((LINE_SIZE / WORD_SIZE) == 1) || (word_idx == s);
        wire fill_sec_en = ((LINE_SIZE / SECTOR_SIZE) == 1)
                        || (sector_idx == ((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)'(SLICE_SECTOR));
        wire slice_read = (read && word_en) || ((fill || flush) && WRITEBACK);
        wire slice_write;
        wire [WRENW-1:0]          slice_wren;
        wire [(8 * WORD_SIZE)-1:0] slice_wdata;
        if (WRITE_ENABLE) begin : g_wren
            assign slice_write = (fill && fill_sec_en) || (write && hit_any && word_en);
            assign slice_wren  = fill ? {WORD_SIZE{1'b1}} : write_byteen;
            assign slice_wdata = fill ? fill_data[s] : write_word;
        end else begin : g_no_wren
            assign slice_write = fill && fill_sec_en;
            assign slice_wren  = 1'b1;
            assign slice_wdata = fill_data[s];
        end
        VX_sp_ram #(
            .DATAW   ((8 * WORD_SIZE)),
            .WRENW   (WRENW),
            .SIZE    (DATA_RAM_DEPTH),
            .OUT_REG (1),
            .RDW_MODE ("R")
        ) data_store (
            .clk   (clk),
            .reset (reset),
            .read  (slice_read),
            .write (slice_write),
            .wren  (slice_wren),
            .addr  (data_addr),
            .wdata (slice_wdata),
            .rdata (line_rdata[s])
        );
    end
    assign read_data = line_rdata;
endmodule
