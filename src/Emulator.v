module Emulator(

    input wire clk,
    input wire rst,
    
    
    input wire read_enable,
    input wire wr_stb,
    input wire [1:0] sel,
    
    input wire serial_in,
    input wire uo_sel,
    
    input wire [7:0] ui_in,
    
    output wire [7:0] uo_out,
    input wire serial_bus_in,
    output wire o0_oe,
    output wire serial_oe


);

    wire [7:0] state_address;
    wire [5:0] state_data_out;
    wire [5:0] output_address;
    wire [9:0] output_data_out;
    wire [5:0] current_state;
    wire       tick;
    wire       sr_serial_in;
    wire       sr_serial_out;
    wire       done;
    wire       data_mux_out;
    wire [7:0] parallel_out;
    wire       o1;
    wire       o2;
    wire       addr_write_enable;
    wire       state_write_enable;
    wire       output_write_enable;
    wire [9:0] output_data_in;
    reg  [7:0] out_lo;

    assign addr_write_enable   = !read_enable && wr_stb && (sel == 2'b00);
    assign state_write_enable  = !read_enable && wr_stb && (sel == 2'b01);
    assign output_write_enable = !read_enable && wr_stb && (sel == 2'b11);
    assign output_data_in      = {ui_in[1:0], out_lo};

    always@(posedge clk or negedge rst) begin

        if (!rst) begin

            out_lo <= 8'b0;

        end

        else if (!read_enable && wr_stb && (sel == 2'b10)) begin

            out_lo <= ui_in;

        end

    end

    assign state_address  = read_enable ? {done, sr_serial_in, current_state} : ui_in;
    assign output_address = read_enable ? current_state : ui_in[5:0];
    assign sr_serial_in   = output_data_out[1] ? serial_bus_in    : serial_in;
    assign data_mux_out   = output_data_out[2] ? sr_serial_out : output_data_out[3];

    assign o0_oe     = read_enable && !output_data_out[0];
    assign serial_oe = read_enable && !data_mux_out;
    
    assign o1 = output_data_out[8];
    assign o2 = output_data_out[9];
    assign uo_out = uo_sel ? parallel_out : {6'b0, o2, o1};
    

    Stateram STRAM(
    
        .clk(clk),
        .rst(rst),
        
        .state_address(state_address),
        .addr_write_enable(addr_write_enable),
        .state_write_enable(state_write_enable),
        .state_read_enable(read_enable),
        
        .state_data_in(ui_in[5:0]),
        .state_data_out(state_data_out)
        );
    
    
   Outputram OTRAM(
   
        .clk(clk),
        .rst(rst),
        
        .output_address(output_address),
        .addr_write_enable(addr_write_enable),
        .output_write_enable(output_write_enable),
        .output_read_enable(read_enable),
        
        .output_data_in(output_data_in),
        .output_data_out(output_data_out)
        );
   
   Baudgen BDG(
   
        .clk(clk),
        .rst(rst),
        
        .current_state(state_data_out),
        .enable(read_enable),
        .select(output_data_out[7:6]),
        .next_state(current_state),
        .tick(tick)
        
        );
   
   
   Shiftreg SRG(
   
        .clk(clk),
        .rst(rst),
        
        .load(output_data_out[5]),
        .shift(output_data_out[4] & tick),
        .serial_in(sr_serial_in),
        .parallel_in(ui_in),
        .serial_out(sr_serial_out),
        .parallel_out(parallel_out),
        .done(done)
        
        );
        

endmodule

    
























