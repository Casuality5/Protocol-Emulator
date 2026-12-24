module Outputram(
    
    input wire clk,
    input wire rst,
    input wire [5:0] output_address,
    input wire addr_write_enable,
    input wire output_write_enable,
    input wire output_read_enable,
    
    input wire [9:0]  output_data_in,
    output wire [9:0] output_data_out
    
);

    reg [9:0] outputram [0:63];
    reg [5:0] address;
    integer i;


    always@(posedge clk or negedge rst) begin
    
        if (!rst) begin
        
            address <= 6'b0;

            for (i = 0; i < 64; i = i + 1) begin
            
                outputram[i] <= 10'b0;
                
            end
            
            
        end
        
        else if (addr_write_enable) begin
        
            address <= output_address;
            
        end
        
        else if (output_write_enable) begin
        
            outputram[address] <= output_data_in;
            
            address <= address + 6'b1;
            
        end
        
    end
    
    
    assign output_data_out = output_read_enable ? outputram[output_address] : 10'b0;
    
   
endmodule
