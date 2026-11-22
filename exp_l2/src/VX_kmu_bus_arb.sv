module VX_kmu_bus_arb import VX_gpu_pkg::*; #(
    parameter NUM_INPUTS  = 1,
    parameter NUM_OUTPUTS = 1,
    parameter DEST_LSB    = 0,    
    parameter OUT_BUF     = 0,
    parameter string ARBITER = "R"
) (
    input wire              clk,
    input wire              reset,
    VX_kmu_bus_if  bus_in_if [NUM_INPUTS],
    VX_kmu_bus_if bus_out_if [NUM_OUTPUTS]
);
    localparam PW    = 1 + 1 + KMU_DEST_W + KMU_DATAW;
    localparam LOG_I = $clog2(NUM_INPUTS);
    localparam LOG_O = $clog2(NUM_OUTPUTS);
    localparam SEL_I = (((LOG_I) > 0) ? (LOG_I) : 1);
    localparam SEL_O = (((LOG_O) > 0) ? (LOG_O) : 1);
    localparam PW_DEST = KMU_DATAW;
    localparam PW_EOP  = KMU_DATAW + KMU_DEST_W;
    localparam PW_KIND = KMU_DATAW + KMU_DEST_W + 1;
    wire [NUM_INPUTS-1:0]           bus_valid;
    wire [NUM_INPUTS-1:0][PW-1:0]   bus_data;
    wire [NUM_INPUTS-1:0]           bus_ready;
    wire [NUM_INPUTS-1:0]           in_valid;
    wire [NUM_INPUTS-1:0][PW-1:0]   in_data;
    wire [NUM_INPUTS-1:0]           in_ready;
    for (genvar i = 0; i < NUM_INPUTS; ++i) begin : g_in
        assign bus_valid[i] = bus_in_if[i].valid;
        assign bus_data[i]  = {bus_in_if[i].kind,
                               bus_in_if[i].eop,
                               bus_in_if[i].dest,
                               bus_in_if[i].data};
        assign bus_in_if[i].ready = bus_ready[i];
    end
    assign in_valid  = bus_valid;
    assign in_data   = bus_data;
    assign bus_ready = in_ready;
    wire            m_valid;
    wire [PW-1:0]   m_data;
    wire            m_ready;
    if (NUM_INPUTS > 1) begin : g_fanin
        reg             lock_v;
        reg [SEL_I-1:0] lock_sel;
        wire [NUM_INPUTS-1:0] lock_mask =
            lock_v ? (NUM_INPUTS'(1) << lock_sel) : {NUM_INPUTS{1'b1}};
        wire [NUM_INPUTS-1:0] arb_valid_in = in_valid & lock_mask;
        wire [NUM_INPUTS-1:0] arb_ready_in;
        wire [0:0][SEL_I-1:0] arb_sel_out;
        assign in_ready = arb_ready_in & lock_mask;
        VX_stream_arb #(
            .NUM_INPUTS  (NUM_INPUTS),
            .NUM_OUTPUTS (1),
            .DATAW       (PW),
            .ARBITER     (ARBITER),
            .OUT_BUF     (0)
        ) fanin_arb (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (arb_valid_in),
            .ready_in  (arb_ready_in),
            .data_in   (in_data),
            .data_out  (m_data),
            .sel_out   (arb_sel_out),
            .valid_out (m_valid),
            .ready_out (m_ready)
        );
        wire m_fire = m_valid && m_ready;
        always @(posedge clk) begin
            if (reset) begin
                lock_v   <= 1'b0;
                lock_sel <= '0;
            end else if (m_fire) begin
                lock_v   <= ~m_data[PW_EOP];
                lock_sel <= arb_sel_out[0];
            end
        end
    end else begin : g_fanin_1
        assign m_valid    = in_valid[0];
        assign m_data     = in_data[0];
        assign in_ready[0] = m_ready;
    end
    wire [NUM_OUTPUTS-1:0]         out_valid;
    wire [NUM_OUTPUTS-1:0][PW-1:0] out_data;
    wire [NUM_OUTPUTS-1:0]         out_ready;
    if (NUM_OUTPUTS > 1) begin : g_fanout
        reg             lock_v;
        reg [SEL_O-1:0] lock_sel;
        reg [SEL_O-1:0] rr_ptr;
        wire [SEL_O-1:0] dest_sel = SEL_O'(m_data[PW_DEST +: KMU_DEST_W] >> DEST_LSB);
        reg [SEL_O-1:0] rr_sel;
        always @(*) begin
            rr_sel = rr_ptr;
            for (integer k = NUM_OUTPUTS - 1; k >= 0; --k) begin
                automatic logic [SEL_O-1:0] idx =
                    SEL_O'((32'(rr_ptr) + k) % NUM_OUTPUTS);
                if (out_ready[idx]) begin
                    rr_sel = idx;
                end
            end
        end
        wire [SEL_O-1:0] sel_new = (m_data[PW_KIND] == KMU_KIND_FRAGMENT)
                                 ? dest_sel : rr_sel;
        wire [SEL_O-1:0] sel = lock_v ? lock_sel : sel_new;
        for (genvar o = 0; o < NUM_OUTPUTS; ++o) begin : g_sel
            assign out_valid[o] = m_valid && (sel == SEL_O'(o));
            assign out_data[o]  = m_data;
        end
        assign m_ready = out_ready[sel];
        wire m_fire = m_valid && m_ready;
        wire [SEL_O-1:0] rr_next = (sel == SEL_O'(NUM_OUTPUTS - 1)) ? '0 : (sel + SEL_O'(1));
        always @(posedge clk) begin
            if (reset) begin
                lock_v   <= 1'b0;
                lock_sel <= '0;
                rr_ptr   <= '0;
            end else if (m_fire) begin
                lock_v   <= ~m_data[PW_EOP];
                lock_sel <= sel;
                if (m_data[PW_EOP]) begin
                    rr_ptr <= rr_next;
                end
            end
        end
    end else begin : g_fanout_1
        assign out_valid[0] = m_valid;
        assign out_data[0]  = m_data;
        assign m_ready      = out_ready[0];
    end
    for (genvar o = 0; o < NUM_OUTPUTS; ++o) begin : g_out
        wire [PW-1:0] buf_data;
        VX_elastic_buffer #(
            .DATAW   (PW),
            .SIZE    ((((OUT_BUF & 7) < (2)) ? (OUT_BUF & 7) : (2))),
            .OUT_REG ((((OUT_BUF & 7) < 2) ? (OUT_BUF & 7) : ((OUT_BUF & 7) - 2))),
            .LUTRAM  (((OUT_BUF & 8) != 0))
        ) out_buf (
            .clk       (clk),
            .reset     (reset),
            .valid_in  (out_valid[o]),
            .ready_in  (out_ready[o]),
            .data_in   (out_data[o]),
            .data_out  (buf_data),
            .valid_out (bus_out_if[o].valid),
            .ready_out (bus_out_if[o].ready)
        );
        assign bus_out_if[o].kind = buf_data[PW_KIND];
        assign bus_out_if[o].eop  = buf_data[PW_EOP];
        assign bus_out_if[o].dest = buf_data[PW_DEST +: KMU_DEST_W];
        assign bus_out_if[o].data = buf_data[KMU_DATAW-1:0];
    end
endmodule
