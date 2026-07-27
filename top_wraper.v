// Parameterized Cache Controller with FSM-based Memory Management
// Extracted from: Design and Implementation of a Parameterized Cache Controller
// with FSM-based Memory Management (Piyush Maru, Tejas Raichura)

module top_wraper(
    input wire clk,
    input wire reset,

    input wire cpu_req,
    input wire cpu_rw,
    input wire [11:0] cpu_address,
    input wire [7:0] cpu_data_in,

    output wire [7:0] cpu_data_out,
    output wire cpu_ready,
    output wire cache_hit
);

wire fsm_cache_we;
wire fsm_update_tag;
wire fsm_mem_req;
wire fsm_mem_rw;
wire mem_ready_signal;
wire datapath_hit;
wire mem_to_cache_mux;

wire real_dirty_bit_signal;

assign cache_hit = datapath_hit;

assign mem_to_cache_mux = (fsm_mem_req && !fsm_mem_rw);

cache_controller_fsm FSM (
    .clk(clk),
    .reset(reset),
    .cpu_req(cpu_req),
    .cpu_rw(cpu_rw),
    .cpu_ready(cpu_ready),
    .cache_hit(datapath_hit),
    .cache_dirty(real_dirty_bit_signal),
    .cache_we(fsm_cache_we),
    .update_tag(fsm_update_tag),
    .mem_ready(mem_ready_signal),
    .mem_req(fsm_mem_req),
    .mem_rw(fsm_mem_rw)
);

cache_datapath DATAPATH (
    .clock(clk),
    .reset(reset),
    .cpu_address(cpu_address),
    .cpu_data_in(cpu_data_in),
    .cpu_data_out(cpu_data_out),
    .hit(datapath_hit),
    .dirty_bit(real_dirty_bit_signal),
    .cache_we(fsm_cache_we),
    .mem_to_cache(mem_to_cache_mux),
    .mem_req(fsm_mem_req),
    .mem_rw(fsm_mem_rw),
    .mem_ready(mem_ready_signal)
);

endmodule


module cache_datapath (
    input clock,
    input reset,

    input [11:0] cpu_address,
    input [7:0] cpu_data_in,
    output [7:0] cpu_data_out,
    output hit,

    output dirty_bit,

    input cache_we,
    input mem_to_cache,
    input mem_req,
    input mem_rw,

    output mem_ready
);

wire [1:0] offset;
wire [2:0] index;
wire [6:0] tag;

wire [6:0] tag_out;
wire valid_bit;
wire [31:0] cache_line_out;
wire [31:0] main_memory_block;
wire [31:0] cache_write_data;

assign offset = cpu_address[1:0];
assign index = cpu_address[4:2];
assign tag = cpu_address[11:5];

assign hit = (tag == tag_out) && valid_bit;

assign cpu_data_out = (offset == 2'b00) ? cache_line_out[7:0] :
                       (offset == 2'b01) ? cache_line_out[15:8] :
                       (offset == 2'b10) ? cache_line_out[23:16] :
                                            cache_line_out[31:24] ;

assign cache_write_data = mem_to_cache ? main_memory_block :
    (offset == 2'b00) ? {cache_line_out[31:8], cpu_data_in} :
    (offset == 2'b01) ? {cache_line_out[31:16], cpu_data_in, cache_line_out[7:0]} :
    (offset == 2'b10) ? {cache_line_out[31:24], cpu_data_in, cache_line_out[15:0]} :
                         {cpu_data_in, cache_line_out[23:0]};

wire [11:0] mem_address;

assign mem_address = mem_rw ? {tag_out, index, 2'b00} : {cpu_address[11:2], 2'b00};

cache_sram CSRAM (
    .clock(clock),
    .reset(reset),
    .index(index),
    .we(cache_we),
    .mem_to_cache(mem_to_cache),
    .tag_in(tag),
    .data_in(cache_write_data),
    .tag_out(tag_out),
    .data_out(cache_line_out),
    .valid_out(valid_bit),
    .dirty_out(dirty_bit)
);

main_memory MM (
    .clock(clock),
    .mem_req(mem_req),
    .mem_rw(mem_rw),
    .address(mem_address),
    .data_in(cache_line_out),
    .data_out(main_memory_block),
    .mem_ready(mem_ready)
);

endmodule


module cache_sram(
    input clock,
    input reset,
    input [2:0] index,
    input we,
    input mem_to_cache,
    input [6:0] tag_in,
    input [31:0] data_in,
    output [6:0] tag_out,
    output [31:0] data_out,
    output valid_out,
    output dirty_out
);

reg [31:0] data_array [0:7];
reg [6:0] tag_array [0:7];
reg valid_array[0:7];
reg dirty_array[0:7];

integer i;

always @(posedge clock) begin
    if (reset) begin
        for(i = 0; i < 8; i = i + 1) begin
            data_array[i] <= 32'b0;
            tag_array[i] <= 7'b0;
            valid_array[i] <= 1'b0;
            dirty_array[i] <= 1'b0;
        end
    end else if (we) begin
        data_array[index] <= data_in;
        tag_array[index] <= tag_in;
        valid_array[index] <= 1'b1;
        dirty_array[index] <= !mem_to_cache;
    end
end

assign data_out = data_array[index];
assign tag_out = tag_array[index];
assign valid_out = valid_array[index];
assign dirty_out = dirty_array[index];

endmodule


module main_memory(
    input clock,
    input mem_req,
    input mem_rw,
    input [11:0] address,
    input [31:0] data_in,
    output reg [31:0] data_out,
    output reg mem_ready
);

reg [31:0] memory [0:1023];
wire [9:0] block_addr;

assign block_addr = address[11:2];

integer i;
initial begin
    for(i = 0; i < 1024; i = i + 1) begin
        memory[i] = 32'h00000000;
    end
end

always @(posedge clock) begin
    mem_ready <= 1'b0;

    if (mem_req) begin
        if (mem_rw == 1'b0) begin
            data_out <= memory[block_addr];
        end else begin
            memory[block_addr] <= data_in;
        end
        mem_ready <= 1'b1;
    end
end

endmodule


module cache_controller_fsm (
    input wire clk,
    input wire reset,

    input wire cpu_req,
    input wire cpu_rw,
    output reg cpu_ready,

    input wire cache_hit,
    input wire cache_dirty,
    output reg cache_we,
    output reg update_tag,

    input wire mem_ready,
    output reg mem_req,
    output reg mem_rw
);

localparam [1:0]
    IDLE       = 2'b00,
    COMPARE    = 2'b01,
    ALLOCATE   = 2'b10,
    WRITE_BACK = 2'b11;

reg [1:0] current_state, next_state;

always @(posedge clk or posedge reset) begin
    if (reset) current_state <= IDLE;
    else current_state <= next_state;
end

always @(*) begin
    next_state = current_state;
    case (current_state)
        IDLE: if (cpu_req) next_state = COMPARE;
        COMPARE: begin
            if (cache_hit) next_state = IDLE;
            else if (cache_dirty) next_state = WRITE_BACK;
            else next_state = ALLOCATE;
        end
        ALLOCATE: if (mem_ready) next_state = COMPARE;
        WRITE_BACK: if (mem_ready) next_state = ALLOCATE;
        default: next_state = IDLE;
    endcase
end

always @(*) begin
    cpu_ready = 1'b0;
    cache_we = 1'b0;
    update_tag = 1'b0;
    mem_req = 1'b0;
    mem_rw = 1'b0;

    case (current_state)
        COMPARE: begin
            if (cache_hit) begin
                cpu_ready = 1'b1;
                if (cpu_rw) begin
                    cache_we = 1'b1;
                    update_tag = 1'b1;
                end
            end
        end
        ALLOCATE: begin
            mem_req = 1'b1;
            mem_rw = 1'b0;
            if (mem_ready) begin
                cache_we = 1'b1;
                update_tag = 1'b1;
            end
        end
        WRITE_BACK: begin
            mem_req = 1'b1;
            mem_rw = 1'b1;
        end
    endcase
end

endmodule