module Stateram(
    
    input wire clk,
    input wire rst,
    input wire [7:0] state_address,
    input wire addr_write_enable,
    input wire state_write_enable,
    input wire state_read_enable,
    
    input wire [5:0]  state_data_in,
    output wire [5:0] state_data_out
    
);

    reg [5:0] stateram [0:255];
    reg [7:0] address;
    integer i;


    always@(posedge clk or negedge rst) begin
    
        if (!rst) begin
        
            address <= 8'b0;
        
            for (i = 0; i < 256; i = i + 1) begin
            
                stateram[i] <= 6'b0;
                
            end
            
            
        end
        
        else if (addr_write_enable) begin
        
            address <= state_address;
            
        end
        
        else if (state_write_enable) begin
        
            stateram[address] <= state_data_in;
            
            address <= address + 8'b1;
            
        end
        
    end
    
    
    assign state_data_out = state_read_enable ? stateram[state_address] : 6'b0;
    
   
endmodule
