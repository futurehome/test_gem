module VX_stream_omega #(
    parameter NUM_INPUTS    = 4,
    parameter NUM_OUTPUTS   = 4,
    parameter RADIX         = 2,
    parameter DATAW         = 4,
    parameter ARBITER       = "R",
    parameter OUT_BUF       = 0,
    parameter MAX_FANOUT    = 8,
    parameter PERF_CTR_BITS = 32,
    parameter IN_WIDTH      = (((NUM_INPUTS) > 1) ? $clog2(NUM_INPUTS) : 1),
    parameter OUT_WIDTH     = (((NUM_OUTPUTS) > 1) ? $clog2(NUM_OUTPUTS) : 1)
) (
    input wire                              clk,
    input wire                              reset,
    input wire [NUM_INPUTS-1:0]             valid_in,
    input wire [NUM_INPUTS-1:0][DATAW-1:0]  data_in,
    input wire [NUM_INPUTS-1:0][OUT_WIDTH-1:0] sel_in,
    output wire [NUM_INPUTS-1:0]            ready_in,
    output wire [NUM_OUTPUTS-1:0]           valid_out,
    output wire [NUM_OUTPUTS-1:0][DATAW-1:0] data_out,
    output wire [NUM_OUTPUTS-1:0][IN_WIDTH-1:0] sel_out,
    input  wire [NUM_OUTPUTS-1:0]           ready_out,
    output wire [PERF_CTR_BITS-1:0]         collisions
);
    if (NUM_INPUTS <= RADIX && NUM_OUTPUTS <= RADIX) begin : g_fallback
        VX_stream_xbar #(
            .NUM_INPUTS    (NUM_INPUTS),
            .NUM_OUTPUTS   (NUM_OUTPUTS),
            .DATAW         (DATAW),
            .ARBITER       (ARBITER),
            .OUT_BUF       (OUT_BUF),
            .MAX_FANOUT    (MAX_FANOUT),
            .PERF_CTR_BITS (PERF_CTR_BITS)
        ) xbar_switch (
            .clk,
            .reset,
            .valid_in,
            .data_in,
            .sel_in,
            .ready_in,
            .valid_out,
            .data_out,
            .sel_out,
            .ready_out,
            .collisions
        );
    end else begin : g_omega
        localparam RADIX_LG     = (((RADIX) > 1) ? $clog2(RADIX) : 1);
        localparam N_INPUTS_M   = (((NUM_INPUTS) > (NUM_OUTPUTS)) ? (NUM_INPUTS) : (NUM_OUTPUTS));
        localparam N_INPUTS_LG  = (($clog2(N_INPUTS_M) + RADIX_LG - 1) / (RADIX_LG));
        localparam N_INPUTS     = RADIX ** N_INPUTS_LG;
        localparam NUM_STAGES   = (((N_INPUTS) > 1) ? $clog2(N_INPUTS) : 1) / RADIX_LG;
        localparam NUM_SWITCHES = N_INPUTS / RADIX;
        typedef struct packed {
            logic [N_INPUTS_LG-1:0] sel_in;
            logic [DATAW-1:0] data;
            logic [IN_WIDTH-1:0] sel_out;
        } omega_t;
        wire [NUM_STAGES-1:0][NUM_SWITCHES-1:0][RADIX-1:0]      switch_valid_in, switch_valid_out;
        omega_t [NUM_STAGES-1:0][NUM_SWITCHES-1:0][RADIX-1:0]   switch_data_in,  switch_data_out;
        wire [NUM_STAGES-1:0][NUM_SWITCHES-1:0][RADIX-1:0][RADIX_LG-1:0] switch_sel_in;
        wire [NUM_STAGES-1:0][NUM_SWITCHES-1:0][RADIX-1:0]      switch_ready_in, switch_ready_out;
        for (genvar i = 0; i < N_INPUTS; ++i) begin : g_tie_inputs
            localparam DST_IDX = ((i << 1) | (i >> (N_INPUTS_LG-1))) & (N_INPUTS-1);
            localparam switch = DST_IDX / RADIX;
            localparam port = DST_IDX % RADIX;
            if (i < NUM_INPUTS) begin : g_valid
                assign switch_valid_in[0][switch][port] = valid_in[i];
                assign switch_data_in[0][switch][port] = '{
                    sel_in:  N_INPUTS_LG'(sel_in[i]),
                    data:    data_in[i],
                    sel_out: IN_WIDTH'(i)
                };
                assign ready_in[i] = switch_ready_in[0][switch][port];
            end else begin : g_padding
                assign switch_valid_in[0][switch][port] = 0;
                assign switch_data_in[0][switch][port] = 'x;
            end
        end
        for (genvar stage = 0; stage < NUM_STAGES; ++stage) begin : g_sel_in
            for (genvar switch = 0; switch < NUM_SWITCHES; ++switch) begin : g_switches
                for (genvar port = 0; port < RADIX; ++port) begin : g_ports
                    assign switch_sel_in[stage][switch][port] = switch_data_in[stage][switch][port].sel_in[(NUM_STAGES-1-stage) * RADIX_LG +: RADIX_LG];
                end
            end
        end
        for (genvar stage = 0; stage < NUM_STAGES-1; ++stage) begin : g_stages
            for (genvar switch = 0; switch < NUM_SWITCHES; ++switch) begin : g_switches
                for (genvar port = 0; port < RADIX; port++) begin : g_ports
                    localparam lane = switch * RADIX + port;
                    localparam dst_lane = ((lane << 1) | (lane >> (N_INPUTS_LG-1))) & (N_INPUTS-1);
                    localparam dst_switch = dst_lane / RADIX;
                    localparam dst_port = dst_lane % RADIX;
                    assign switch_valid_in[stage+1][dst_switch][dst_port] = switch_valid_out[stage][switch][port];
                    assign switch_data_in[stage+1][dst_switch][dst_port] = switch_data_out[stage][switch][port];
                    assign switch_ready_out[stage][switch][port] = switch_ready_in[stage+1][dst_switch][dst_port];
                end
            end
        end
        for (genvar switch = 0; switch < NUM_SWITCHES; ++switch) begin : g_switches
            for (genvar stage = 0; stage < NUM_STAGES; ++stage) begin : g_stages
                VX_stream_xbar #(
                    .NUM_INPUTS   (RADIX),
                    .NUM_OUTPUTS  (RADIX),
                    .DATAW        ($bits(omega_t)),
                    .ARBITER      (ARBITER),
                    .OUT_BUF      (OUT_BUF),
                    .MAX_FANOUT   (MAX_FANOUT),
                    .PERF_CTR_BITS(PERF_CTR_BITS)
                 ) xbar_switch (
                    .clk        (clk),
                    .reset      (reset),
                    .valid_in   (switch_valid_in[stage][switch]),
                    .data_in    (switch_data_in[stage][switch]),
                    .sel_in     (switch_sel_in[stage][switch]),
                    .ready_in   (switch_ready_in[stage][switch]),
                    .valid_out  (switch_valid_out[stage][switch]),
                    .data_out   (switch_data_out[stage][switch]),
                    . sel_out (),
                    .ready_out  (switch_ready_out[stage][switch]),
                    . collisions ()
                );
            end
        end
        for (genvar i = 0; i < N_INPUTS; ++i) begin : g_tie_outputs
            localparam switch = i / RADIX;
            localparam port = i % RADIX;
            if (i < NUM_OUTPUTS) begin : g_valid
                assign valid_out[i] = switch_valid_out[NUM_STAGES-1][switch][port];
                assign data_out[i]  = switch_data_out[NUM_STAGES-1][switch][port].data;
                assign sel_out[i]   = switch_data_out[NUM_STAGES-1][switch][port].sel_out;
                assign switch_ready_out[NUM_STAGES-1][switch][port] = ready_out[i];
            end else begin : g_padding
                assign switch_ready_out[NUM_STAGES-1][switch][port] = 0;
            end
        end
        reg [NUM_STAGES-1:0][NUM_SWITCHES-1:0][RADIX-1:0] per_cycle_collision, per_cycle_collision_r;
        wire [$clog2(NUM_STAGES*NUM_SWITCHES*RADIX+1)-1:0] collision_count;
        reg [PERF_CTR_BITS-1:0] collisions_r;
        always @(*) begin
            per_cycle_collision = 0;
            for (integer stage = 0; stage < NUM_STAGES; ++stage) begin
                for (integer switch = 0; switch < NUM_SWITCHES; ++switch) begin
                    for (integer port_a = 0; port_a < RADIX; ++port_a) begin
                        for (integer port_b = port_a + 1; port_b < RADIX; ++port_b) begin
                            per_cycle_collision[stage][switch][port_a] |= switch_valid_in[stage][switch][port_a]
                                                                       && switch_valid_in[stage][switch][port_b]
                                                                       && (switch_sel_in[stage][switch][port_a] == switch_sel_in[stage][switch][port_b])
                                                                       && (switch_ready_in[stage][switch][port_a] | switch_ready_in[stage][switch][port_b]);
                        end
                    end
                end
            end
        end
    VX_pipe_register #( 
        .DATAW  ($bits(per_cycle_collision_r)), 
        .RESETW ($bits(per_cycle_collision_r)), 
        .DEPTH  (1) 
    ) __buffer_ex0 ( 
        .clk      (clk), 
        .reset    (reset), 
        .enable   (1'b1), 
        .data_in  (per_cycle_collision), 
        .data_out (per_cycle_collision_r) 
    );
    VX_popcount #( 
        .N ($bits(per_cycle_collision_r)), 
        .MODEL (1) 
    ) __pop_count_ex0 ( 
        .data_in  (per_cycle_collision_r), 
        .data_out (collision_count) 
    );
        always @(posedge clk) begin
            if (reset) begin
                collisions_r <= '0;
            end else begin
                collisions_r <= collisions_r + PERF_CTR_BITS'(collision_count);
            end
        end
        assign collisions = collisions_r;
    end
endmodule
