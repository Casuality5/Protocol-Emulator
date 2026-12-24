module Shiftreg(

    input wire clk,
    input wire rst,
    
    input wire load,
    input wire shift,
    
    input wire serial_in,
    
    input wire [7:0] parallel_in,
    
    output wire serial_out,
    output wire [7:0] parallel_out,
    
    output wire done
    );
    
    
    reg [7:0] shiftreg;
    reg [2:0] counter;
    
    
    always@(posedge clk or negedge rst) begin
    
    
        if (!rst) begin
        
            counter <= 3'b0;
            shiftreg <= 8'b0;
            
        end
        
        else begin
        
            if (load && !shift) begin
                shiftreg <= parallel_in;
                counter <= 3'b0;
            end
            
            else if (shift) begin
                
                shiftreg <= {shiftreg[6:0], serial_in};
                counter <= counter + 3'b1;
                
            end
            
        end
    
    end


assign serial_out = shiftreg[7];
assign parallel_out = shiftreg;
assign done = &counter;     
    
endmodule
