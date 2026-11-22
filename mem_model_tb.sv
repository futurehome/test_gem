`timescale 1ns/1ps

module tb;
    localparam LAT = 8;

    reg clk = 0;
    reg reset = 1;
    always #5 clk = ~clk;

    reg         dev_req_valid = 0;
    reg         dev_req_rw = 0;
    reg  [63:0] dev_req_byteen = 0;
    reg  [25:0] dev_req_addr = 0;
    reg  [511:0] dev_req_data = 0;
    reg  [11:0] dev_req_tag = 0;
    wire        dev_req_ready;
    wire        dev_rsp_valid;
    wire [511:0] dev_rsp_data;
    wire [11:0] dev_rsp_tag;
    reg         dev_rsp_ready = 1;

    reg         host_wr_valid = 0;
    reg  [25:0] host_wr_sector = 0;
    reg  [63:0] host_wr_byteen = 0;
    reg  [511:0] host_wr_data = 0;

    VX_mem_model #(.DEPTH(1024), .LATENCY(LAT)) dut (
        .clk(clk), .reset(reset),
        .dev_req_valid(dev_req_valid), .dev_req_rw(dev_req_rw),
        .dev_req_byteen(dev_req_byteen), .dev_req_addr(dev_req_addr),
        .dev_req_data(dev_req_data), .dev_req_tag(dev_req_tag),
        .dev_req_ready(dev_req_ready),
        .dev_rsp_valid(dev_rsp_valid), .dev_rsp_data(dev_rsp_data),
        .dev_rsp_tag(dev_rsp_tag), .dev_rsp_ready(dev_rsp_ready),
        .host_wr_valid(host_wr_valid), .host_wr_sector(host_wr_sector),
        .host_wr_byteen(host_wr_byteen), .host_wr_data(host_wr_data)
    );

    integer errors = 0;

    task host_write(input [25:0] sect, input [63:0] be, input [511:0] data);
        begin
            @(negedge clk);
            host_wr_valid  = 1;
            host_wr_sector = sect;
            host_wr_byteen = be;
            host_wr_data   = data;
            @(negedge clk);
            host_wr_valid  = 0;
            host_wr_byteen = 0;
        end
    endtask

    reg [511:0] got;
    integer latency;

    task dev_read(input [25:0] sect, input [11:0] tag);
        integer c;
        begin
            @(negedge clk);
            dev_req_valid = 1; dev_req_rw = 0;
            dev_req_addr = sect; dev_req_tag = tag;
            dev_req_byteen = {64{1'b1}};
            @(negedge clk);
            dev_req_valid = 0;
            c = 0;
            while (!dev_rsp_valid && c < 100) begin
                @(negedge clk); c = c + 1;
            end
            latency = c + 1;
            got = dev_rsp_data;
            if (dev_rsp_tag !== tag) begin
                $display("FAIL: rsp tag got %0d want %0d", dev_rsp_tag, tag);
                errors = errors + 1;
            end
        end
    endtask

    task dev_write(input [25:0] sect, input [63:0] be, input [511:0] data, input [11:0] tag);
        begin
            @(negedge clk);
            dev_req_valid = 1; dev_req_rw = 1;
            $display("DBG write sect=%0d be=%h ready=%b", sect, be, dev_req_ready);
            dev_req_addr = sect; dev_req_tag = tag;
            dev_req_byteen = be; dev_req_data = data;
            @(negedge clk);
            dev_req_valid = 0; dev_req_byteen = 0; dev_req_data = 0;
            @(negedge clk);
        end
    endtask

    localparam [511:0] PAT_A = {504'h0, 8'hAA, 8'hBB, 8'hCC, 8'hDD};
    localparam [511:0] PAT_B = 512'hF0E0D0C0B0A090807060504030201000;

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;

        // host write: low 4 bytes only
        host_write(0, 64'h0000_0000_0000_000F, PAT_A);
        // host write: full sector 1
        host_write(1, {64{1'b1}}, PAT_B);

        // device read back sector 0 (byte enables must have kept other bytes 0)
        dev_read(0, 12'h123);
        if (got !== {504'h0, PAT_A[31:0]}) begin
            $display("FAIL sector0: got %h want %h", got, {504'h0, PAT_A[31:0]});
            errors = errors + 1;
        end
        if (latency !== LAT) begin
            $display("FAIL latency: got %0d want %0d", latency, LAT);
            errors = errors + 1;
        end

        // device read sector 1: full pattern
        dev_read(1, 12'h001);
        if (got !== (PAT_B & 64'hFF)) begin
            $display("FAIL sector1: got %h want %h", got, PAT_B);
            errors = errors + 1;
        end

        // device partial write to sector 2, then read back
        dev_write(2, 64'hFF, PAT_B, 12'h200);
        $display("DBG mem[2] after write = %h", dut.mem[2]);
        dev_read(2, 12'h002);
        if (got !== (PAT_B & 64'hFF)) begin
            $display("FAIL sector2 write: got %h", got);
            errors = errors + 1;
        end

        // back-to-back reads must stay in order
        @(negedge clk);
        dev_req_valid = 1; dev_req_rw = 0; dev_req_addr = 1; dev_req_tag = 12'h301;
        @(negedge clk);
        dev_req_valid = 1; dev_req_rw = 0; dev_req_addr = 0; dev_req_tag = 12'h302;
        @(negedge clk);
        dev_req_valid = 0;
        @(negedge clk); @(negedge clk); @(negedge clk); @(negedge clk);
        wait (dev_rsp_valid);
        if (dev_rsp_tag !== 12'h301 || dev_rsp_data !== PAT_B) begin
            $display("FAIL ordered rsp1 tag=%h data=%h", dev_rsp_tag, dev_rsp_data);
            errors = errors + 1;
        end
        dev_rsp_ready = 0;
        @(negedge clk);
        dev_rsp_ready = 1;
        @(negedge clk);
        wait (dev_rsp_valid);
        if (dev_rsp_tag !== 12'h302) begin
            $display("FAIL ordered rsp2 tag=%h", dev_rsp_tag);
            errors = errors + 1;
        end

        if (errors == 0) $display("PASS");
        else $display("FAILED: %0d errors", errors);
        $finish;
    end

    initial begin
        #100000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
