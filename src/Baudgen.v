module Baudgen(

    input wire clk,
    input wire rst,
    
    input wire [5:0] current_state,
    input wire enable,
    
    input wire [1:0] select,
    
    output reg [5:0] next_state,
    output reg tick
    
    );
    
    reg [7:0] full_tick;
    reg [3:0] half_tick;
    reg [1:0] short_tick;

    always@(*) begin

        tick = 1'b0;

        case (select)

        2'b00: tick = &full_tick;

        2'b01: tick = &half_tick;

        2'b10: tick = &short_tick;

        2'b11: tick = 1'b1;

        endcase

    end
    
    always@(posedge clk or negedge rst) begin
    
        if (!rst) begin
        
            next_state <= 6'b0;
            full_tick  <= 8'b0;
            half_tick  <= 4'b0;
            short_tick <= 2'b0;
            
        end

        else if (!enable) begin

            next_state <= 6'b0;
            full_tick  <= 8'b0;
            half_tick  <= 4'b0;
            short_tick <= 2'b0;

        end
        
        else begin
        
            full_tick  <= 8'b0;
            half_tick  <= 4'b0;
            short_tick <= 2'b0;
        
        
            case (select) 
            
            2'b00: begin
            
                if (&full_tick) next_state <= current_state;
                
                full_tick <= full_tick + 8'b1;
                
                end
                
            2'b01: begin
            
                if (&half_tick) next_state <= current_state;
                
                half_tick <= half_tick + 4'b1;
                
                end
                
            2'b10: begin
            
                if (&short_tick) next_state <= current_state;
                
                short_tick <= short_tick + 2'b1;
                
                end
                
            2'b11: next_state <= current_state;
            
            endcase
            
        end
        
    end
    
endmodule
    
    
