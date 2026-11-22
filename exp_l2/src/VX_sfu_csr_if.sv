interface VX_sfu_csr_if import VX_gpu_pkg::*; #(
    parameter NUM_LANES = 4,
    parameter PID_WIDTH = (((4 / NUM_LANES) > 1) ? $clog2(4 / NUM_LANES) : 1)
) ();
    wire                            read_enable;
    wire [12-1:0]    read_addr;
    wire [UUID_WIDTH-1:0]           read_uuid;
    wire [NW_WIDTH-1:0]            read_wid;
    wire [(((PID_WIDTH) > 0) ? (PID_WIDTH) : 1)-1:0]       read_pid;
    wire [NUM_LANES-1:0]            read_tmask;
    wire [NUM_LANES-1:0][32-1:0] read_data;
    wire                            write_enable;
    wire [12-1:0]    write_addr;
    wire [32-1:0]                write_data;
    wire [UUID_WIDTH-1:0]           write_uuid;
    wire [NW_WIDTH-1:0]            write_wid;
    wire [(((PID_WIDTH) > 0) ? (PID_WIDTH) : 1)-1:0]       write_pid;
    wire [NUM_LANES-1:0]            write_tmask;
    modport master (
        output read_enable, read_addr, read_uuid, read_wid, read_pid, read_tmask,
        input  read_data,
        output write_enable, write_addr, write_data, write_uuid, write_wid, write_pid, write_tmask
    );
    modport slave (
        input  read_enable, read_addr, read_uuid, read_wid, read_pid, read_tmask,
        output read_data,
        input  write_enable, write_addr, write_data, write_uuid, write_wid, write_pid, write_tmask
    );
endinterface
