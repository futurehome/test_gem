module VX_cache_tags import VX_gpu_pkg::*; #(
    parameter CACHE_SIZE    = 1024,            
    parameter LINE_SIZE     = 16,              
    parameter NUM_BANKS     = 1,               
    parameter NUM_WAYS      = 1,               
    parameter WORD_SIZE     = 1,               
    parameter SECTOR_SIZE   = LINE_SIZE,       
    parameter WRITEBACK     = 0,               
    parameter AMO_ENABLE    = 0                
) (
    input wire                          clk,
    input wire                          reset,
    input wire                          stall,
    input wire                          init,
    input wire                          flush,
    input wire                          fill,
    input wire                          read,
    input wire                          write,
    input wire                          invalidate,  
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]  line_idx,
    input wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0]  line_idx_n,
    input wire [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0]   line_tag,
    input wire [((($clog2((LINE_SIZE / SECTOR_SIZE))) > 0) ? ($clog2((LINE_SIZE / SECTOR_SIZE))) : 1)-1:0] sector_idx,  
    input wire [((($clog2(NUM_WAYS)) > 0) ? ($clog2(NUM_WAYS)) : 1)-1:0]  evict_way,
    input wire [NUM_WAYS-1:0]           fill_way_oh,
    output wire [NUM_WAYS-1:0]          tag_matches,
    output wire [NUM_WAYS-1:0]          line_present,
    output wire                         evict_dirty,
    output wire [(LINE_SIZE / SECTOR_SIZE)-1:0] evict_dirty_mask,
    output wire [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0]  evict_tag
);
    localparam SEC = (LINE_SIZE / SECTOR_SIZE);
    wire [SEC-1:0] sec_oh = SEC'(1) << sector_idx;
    wire [NUM_WAYS-1:0][((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0] read_tag;
    wire [NUM_WAYS-1:0][SEC-1:0] read_valid;
    wire [NUM_WAYS-1:0][SEC-1:0] read_dirty;
    if (WRITEBACK) begin : g_evict_tag_wb
        assign evict_dirty = (| read_dirty[evict_way]);  
        assign evict_dirty_mask = read_dirty[evict_way];
        assign evict_tag = read_tag[evict_way];
    end else begin : g_evict_tag_wt
        assign evict_dirty = 1'b0;
        assign evict_dirty_mask = '0;
        assign evict_tag = '0;
    end
    wire [NUM_WAYS-1:0] line_write;
    wire [NUM_WAYS-1:0][((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0] line_wdata;
    wire [NUM_WAYS-1:0][((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0] tag_rdata;
    wire [NUM_WAYS-1:0][SEC-1:0] valid_wren;
    wire [NUM_WAYS-1:0][SEC-1:0] valid_wdata;
    wire [NUM_WAYS-1:0][SEC-1:0] valid_rdata;
    wire [NUM_WAYS-1:0][SEC-1:0] dirty_wren;
    wire [NUM_WAYS-1:0][SEC-1:0] dirty_wdata;
    wire [NUM_WAYS-1:0][SEC-1:0] dirty_rdata;
    for (genvar i = 0; i < NUM_WAYS; ++i) begin : g_way_decode
        wire way_en   = (NUM_WAYS == 1) || (evict_way == i);
        wire do_init  = init;  
        wire do_fill  = fill && ((NUM_WAYS == 1) || fill_way_oh[i]);
        wire do_flush = flush && (!WRITEBACK || way_en);  
        wire do_write = WRITEBACK && write && tag_matches[i];  
        assign line_write[i] = do_fill;
        assign line_wdata[i] = line_tag;
        wire rdw_fill_raw;
        wire [SEC-1:0] rdw_sec_oh;
        wire [((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))-1:0]  rdw_tag;
        wire [$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1:0] rdw_set;
        wire rdw_refill;
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_fill_raw)), 
        .RESETW (1), 
        .DEPTH  (1) 
    ) __buffer_exrfr ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (do_fill), 
        .data_out (rdw_fill_raw) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_sec_oh)), 
        .RESETW ($bits(rdw_sec_oh)), 
        .DEPTH  (1) 
    ) __buffer_exrso ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (sec_oh), 
        .data_out (rdw_sec_oh) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_tag)), 
        .RESETW ($bits(rdw_tag)), 
        .DEPTH  (1) 
    ) __buffer_exrtg ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (line_tag), 
        .data_out (rdw_tag) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_set)), 
        .RESETW ($bits(rdw_set)), 
        .DEPTH  (1) 
    ) __buffer_exrst ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (line_idx), 
        .data_out (rdw_set) 
    );
        wire way_filled = rdw_fill_raw && (line_idx == rdw_set);
        wire tag_eq = way_filled ? (line_tag == rdw_tag) : (line_tag == tag_rdata[i]);
        wire raw_hit = read_valid[i][sector_idx] && tag_eq;
        wire do_inval = (AMO_ENABLE != 0) && invalidate && raw_hit;
        wire fill_refill = do_fill && tag_eq && (| read_valid[i]);
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_refill)), 
        .RESETW (1), 
        .DEPTH  (1) 
    ) __buffer_exrrf ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (do_fill && fill_refill), 
        .data_out (rdw_refill) 
    );
        wire [SEC-1:0] vset_oh = do_fill ? sec_oh : {SEC{1'b0}};
        wire [SEC-1:0] vclr_oh = ((do_init || do_flush)     ? {SEC{1'b1}} : {SEC{1'b0}})
                               | ((do_fill && ~fill_refill) ? ~sec_oh     : {SEC{1'b0}})
                               | (do_inval                  ? sec_oh      : {SEC{1'b0}});
        assign valid_wren[i]  = vset_oh | vclr_oh;
        assign valid_wdata[i] = vset_oh;
        wire [SEC-1:0] rdata_valid = valid_rdata[i];
        assign read_tag[i]   = way_filled ? rdw_tag : tag_rdata[i];
        assign read_valid[i] = way_filled ? (rdw_refill ? (rdata_valid | rdw_sec_oh) : rdw_sec_oh)
                                          : rdata_valid;
        if (WRITEBACK) begin : g_dirty
            wire [SEC-1:0] dset_oh  = do_write ? sec_oh : {SEC{1'b0}};
            wire           dclr_all = do_init || do_flush || (do_fill && ~fill_refill);
            wire [SEC-1:0] dclr_oh  = (do_inval ? sec_oh : {SEC{1'b0}})
                                    | ((do_fill && fill_refill) ? sec_oh : {SEC{1'b0}});
            assign dirty_wren[i]  = dset_oh | dclr_oh | {SEC{dclr_all}};
            assign dirty_wdata[i] = dset_oh;  
            wire same_set = (line_idx == line_idx_n);
            wire [SEC-1:0] rdw_dset, rdw_dclr;
            wire rdw_dclr_all;
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_dset)), 
        .RESETW (SEC), 
        .DEPTH  (1) 
    ) __buffer_exrds ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  ((same_set ? dset_oh : {SEC{1'b0}})), 
        .data_out (rdw_dset) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_dclr)), 
        .RESETW (SEC), 
        .DEPTH  (1) 
    ) __buffer_exrdc ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  ((same_set ? dclr_oh : {SEC{1'b0}})), 
        .data_out (rdw_dclr) 
    );
    VX_pipe_register #( 
        .DATAW  ($bits(rdw_dclr_all)), 
        .RESETW (1), 
        .DEPTH  (1) 
    ) __buffer_exrda ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (~stall), 
        .data_in  (same_set && dclr_all), 
        .data_out (rdw_dclr_all) 
    );
            assign read_dirty[i] = (dirty_rdata[i] & ~rdw_dclr & ~{SEC{rdw_dclr_all}}) | rdw_dset;
        end else begin : g_no_dirty
            assign dirty_wren[i]  = '0;
            assign dirty_wdata[i] = '0;
            assign read_dirty[i]  = {SEC{1'b0}};
        end
        assign tag_matches[i] = raw_hit;
        assign line_present[i] = tag_eq && (| read_valid[i]);
    end
    VX_dp_ram #(
        .DATAW (NUM_WAYS * ((32-$clog2(WORD_SIZE))-1-((1+((1+(0+$clog2((LINE_SIZE / WORD_SIZE))-1))+$clog2(NUM_BANKS)-1))+$clog2(((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS)))-1))),
        .WRENW (NUM_WAYS),
        .SIZE  (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
        .OUT_REG (1),
        .RDW_MODE ("R")
    ) tag_store (
        .clk   (clk),
        .reset (reset),
        .read  (~stall),
        .write (fill),
        .wren  (line_write),
        .waddr (line_idx),
        .raddr (line_idx_n),
        .wdata (line_wdata),
        .rdata (tag_rdata)
    );
    VX_dp_ram #(
        .DATAW    (NUM_WAYS * SEC),
        .WRENW    (NUM_WAYS * SEC),
        .SIZE     (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
        .OUT_REG  (1),
        .LUTRAM   (1),
        .RDW_MODE ("R")
    ) valid_store (
        .clk   (clk),
        .reset (reset),
        .read  (~stall),
        .write (| valid_wren),
        .wren  (valid_wren),
        .waddr (line_idx),
        .raddr (line_idx_n),
        .wdata (valid_wdata),
        .rdata (valid_rdata)
    );
    if (WRITEBACK) begin : g_dirty_store
        VX_dp_ram #(
            .DATAW    (NUM_WAYS * SEC),
            .WRENW    (NUM_WAYS * SEC),
            .SIZE     (((CACHE_SIZE / NUM_BANKS) / (LINE_SIZE * NUM_WAYS))),
            .OUT_REG  (1),
            .LUTRAM   (1),
            .RDW_MODE ("R")
        ) dirty_store (
            .clk   (clk),
            .reset (reset),
            .read  (~stall),
            .write (| dirty_wren),
            .wren  (dirty_wren),
            .waddr (line_idx),
            .raddr (line_idx_n),
            .wdata (dirty_wdata),
            .rdata (dirty_rdata)
        );
    end else begin : g_no_dirty_store
        assign dirty_rdata = '0;
    end
endmodule
